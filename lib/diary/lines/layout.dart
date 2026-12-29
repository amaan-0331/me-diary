import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Color;

import '../model.dart';
import '../store.dart';

double _ease(double u) {
  u = u.clamp(0, 1).toDouble();
  return u * u * (3 - 2 * u);
}

/// One person's line, placed. You sit in the centre (lane 0); everyone else
/// is a number of lanes to your left (negative) or right (positive), worked
/// out afresh for every moment so lines slide in when someone arrives and
/// the gap closes after someone leaves.
class LinePerson {
  LinePerson({
    required this.id,
    required this.name,
    required this.color,
    required this.start,
    this.end,
    this.exit,
    this.dated = true,
    this.isYou = false,
    this.side = 0,
    this.ring = 0,
  }) : seed = _seedOf(id);

  final String id;
  final String name;
  final Color color;
  final double start;
  final double? end;

  /// How the line ends, when it does.
  final Left? exit;

  /// False when no date was given and [start] is a guess: the line fades in.
  final bool dated;
  final bool isYou;

  /// Left of you (-1), right (1), or you (0).
  int side;

  /// How far from you, by how you're related: smaller is closer.
  double ring;

  /// This line's own phase for its gentle drift.
  final double seed;

  double _t0 = 0, _step = 1;
  int _i0 = 0;
  Float32List _lanes = Float32List(0);

  bool aliveAt(double t) => start <= t && (end == null || end! >= t);

  /// Lanes from you at [t] (between samples, interpolated).
  double lane(double t) {
    if (_lanes.isEmpty) return 0;
    final u = (t - _t0) / _step - _i0;
    if (u <= 0) return _lanes.first;
    final last = _lanes.length - 1;
    if (u >= last) return _lanes[last];
    final i = u.floor();
    return _lanes[i] + (_lanes[i + 1] - _lanes[i]) * (u - i);
  }

  static double _seedOf(String id) {
    var h = 2166136261;
    for (final c in id.codeUnits) {
      h = ((h ^ c) * 16777619) & 0xFFFFFFFF;
    }
    return h / 4294967296;
  }
}

/// Two lines twined together for a while.
class LineCouple {
  const LineCouple({required this.a, required this.b, required this.from, required this.to});

  /// The line the other twines around: you, or the one closer to you.
  final String a;
  final String b;
  final double from;

  /// When they part (infinity while still together).
  final double to;

  /// How twined they are at [t], 0–1.
  double strength(double t) => _ease((t - from) / 1.4) * (1 - _ease((t - to) / .9));

  bool togetherAt(double t) => t >= from && t < to;

  String other(String id) => id == a ? b : a;
}

class LineMemory {
  const LineMemory({required this.entryId, required this.who, required this.at, required this.t, required this.when, required this.text});

  final String entryId;
  final String who;

  /// When it was.
  final double at;

  /// Where its bead is: at the end of their line, for one from after that.
  final double t;
  final String when;
  final String text;
}

class LinesData {
  LinesData({
    required this.minT,
    required this.nowT,
    required this.people,
    required this.memories,
    required this.youId,
    required this.youStart,
    required this.couples,
    required this.t0,
    required this.step,
    required this.extentMin,
    required this.extentMax,
  });

  final double minT;
  final double nowT;
  final List<LinePerson> people;

  /// Oldest first.
  final List<LineMemory> memories;
  final String youId;
  final double youStart;
  final List<LineCouple> couples;

  /// Lane samples: one every [step] years from [t0].
  final double t0;
  final double step;

  /// The outermost lanes in use, left and right, at each sample.
  final Float32List extentMin;
  final Float32List extentMax;

  late final Map<String, LinePerson> byId = {for (final p in people) p.id: p};

  late final Map<String, List<LineCouple>> couplesOf = () {
    final out = <String, List<LineCouple>>{};
    for (final c in couples) {
      (out[c.a] ??= []).add(c);
      (out[c.b] ??= []).add(c);
    }
    return out;
  }();

  /// The couple [id] is most twined in at [t], and how much.
  (LineCouple, double)? coupleAt(String id, double t) {
    (LineCouple, double)? best;
    for (final c in couplesOf[id] ?? const <LineCouple>[]) {
      final m = c.strength(t);
      if (m > 0 && (best == null || m > best.$2)) best = (c, m);
    }
    return best;
  }

  /// The furthest any line gets from you, in lanes, over all time.
  late final double widest = () {
    var w = 1.0;
    for (var i = 0; i < extentMin.length; i++) {
      w = math.max(w, math.max(-extentMin[i], extentMax[i]));
    }
    return w;
  }();

  late final double leftmost = extentMin.isEmpty ? 0 : extentMin.reduce(math.min);
  late final double rightmost = extentMax.isEmpty ? 0 : extentMax.reduce(math.max);
}

final _cache = Expando<(int, int, LinesData)>();

/// Lays out everyone's lines from the diary. [extra] adds connections that
/// aren't saved yet (to preview them); [now] is for tests.
LinesData buildLines(DiaryStore store, {List<Connection> extra = const [], DateTime? now}) {
  final at = now ?? DateTime.now();
  final day = at.year * 400 + at.month * 32 + at.day;
  final cacheable = extra.isEmpty && now == null;
  if (cacheable) {
    final hit = _cache[store];
    if (hit != null && hit.$1 == store.revision && hit.$2 == day) return hit.$3;
  }
  final data = _build(store, extra, yearOf(at));
  if (cacheable) _cache[store] = (store.revision, day, data);
  return data;
}

LinesData _build(DiaryStore store, List<Connection> extra, double nowT) {
  final people = store.people;
  final you = store.you;
  final conns = [...store.connections, ...extra];
  final entries = store.entries;

  // When each line starts and ends ------------------------------------------

  final firstMemory = <String, double>{};
  for (final e in entries) {
    for (final id in e.people) {
      firstMemory[id] = math.min(firstMemory[id] ?? double.infinity, e.t);
    }
  }
  (double, bool) startOf(Person p) {
    final s = p.since?.t;
    if (s != null) return (s, true);
    if (p.isYou) return (entries.isEmpty ? nowT - 1 : math.min(nowT - 1, entries.last.t), false);
    var best = firstMemory[p.id] ?? double.infinity;
    var dated = false;
    for (final x in conns) {
      if (x.involves(p.id) && x.since != null && x.since!.t < best) {
        best = x.since!.t;
        dated = true;
      }
    }
    return best.isFinite ? (math.min(best, nowT - .5), dated) : (nowT - 1, false);
  }

  final lines = <String, LinePerson>{};
  for (final p in people) {
    final (start, dated) = startOf(p);
    var end = p.left != null ? (p.leftAt?.t ?? nowT) : null;
    if (end != null && end < start) end = start;
    lines[p.id] = LinePerson(
      id: p.id,
      name: p.called,
      color: p.color,
      start: start,
      end: end,
      exit: p.left,
      dated: dated,
      isYou: p.isYou,
    );
  }
  final youLine = lines[you.id]!;

  // Who's related to whom ---------------------------------------------------

  final valid = [for (final c in conns) if (c.a != c.b && lines.containsKey(c.a) && lines.containsKey(c.b)) c];
  final parentsOf = <String, List<String>>{};
  for (final c in valid) {
    if (c.kind == Kind.parent) (parentsOf[c.b] ??= []).add(c.a);
  }

  // Couples: every partnership, each for its own span.
  final couples = <LineCouple>[];
  for (final c in valid.where((c) => c.kind == Kind.partner)) {
    final a = lines[c.a]!, b = lines[c.b]!;
    final from = c.since?.t ?? math.max(a.start, b.start);
    var to = c.until?.t ?? double.infinity;
    for (final e in [a.end, b.end]) {
      if (e != null) to = math.min(to, e);
    }
    if (to <= from) continue;
    couples.add(LineCouple(a: c.a, b: c.b, from: from, to: to));
  }

  // How far each person is from you through family links, and on which
  // side: reached first through a parent or sibling is left (where you
  // come from); through a partner or child, right (the family you made).
  final edges = <String, List<(String, double, int)>>{};
  void edge(String from, String to, double w, int side) => (edges[from] ??= []).add((to, w, side));
  final siblingPairs = <(String, String)>{};
  for (final c in valid) {
    switch (c.kind) {
      case Kind.parent:
        edge(c.b, c.a, 1, -1);
        edge(c.a, c.b, 1, 1);
      case Kind.partner:
        final w = c.involves(you.id) ? .5 : .25;
        edge(c.a, c.b, w, 1);
        edge(c.b, c.a, w, 1);
      case Kind.sibling:
        siblingPairs.add((c.a, c.b));
      case Kind.friend || Kind.other:
        break;
    }
  }
  final childrenOf = <String, List<String>>{};
  parentsOf.forEach((kid, pars) {
    for (final p in pars) {
      (childrenOf[p] ??= []).add(kid);
    }
  });
  for (final kids in childrenOf.values) {
    for (var i = 0; i < kids.length; i++) {
      for (var j = i + 1; j < kids.length; j++) {
        siblingPairs.add((kids[i], kids[j]));
      }
    }
  }
  for (final (a, b) in siblingPairs) {
    edge(a, b, 1.5, -1);
    edge(b, a, 1.5, -1);
  }

  (Map<String, double>, Map<String, int>) reach({bool skipYourPartners = false}) {
    final dist = <String, double>{you.id: 0};
    final side = <String, int>{you.id: 0};
    final done = <String>{};
    while (true) {
      String? best;
      for (final e in dist.entries) {
        if (!done.contains(e.key) && (best == null || e.value < dist[best]!)) best = e.key;
      }
      if (best == null) break;
      done.add(best);
      for (final (to, w, s) in edges[best] ?? const <(String, double, int)>[]) {
        if (skipYourPartners && best == you.id && w == .5) continue;
        final d = dist[best]! + w;
        if (d < (dist[to] ?? double.infinity) - 1e-9) {
          dist[to] = d;
          side[to] = best == you.id ? s : side[best]!;
        }
      }
    }
    return (dist, side);
  }

  final (dist, sideOf) = reach();
  final yourPartners = {for (final c in couples) if (c.a == you.id || c.b == you.id) c.other(you.id)};
  final (distApart, _) = yourPartners.isEmpty ? (dist, sideOf) : reach(skipYourPartners: true);

  // Rings and sides. Anyone who is ever your partner sits right next to you
  // from the day you meet; friends take the lighter side when they arrive.
  for (final l in lines.values) {
    if (l.isYou) continue;
    final group = store.person(l.id)!.group;
    if (yourPartners.contains(l.id)) {
      l
        ..side = 1
        ..ring = .5;
    } else if (dist[l.id] case final d?) {
      l
        ..side = sideOf[l.id]!
        ..ring = d;
    } else {
      l.ring = group == PersonGroup.family ? 6 : (group == PersonGroup.other ? 11 : 10);
      if (group == PersonGroup.family) l.side = -1;
    }
  }
  final byArrival = [...lines.values]..sort((a, b) => a.start.compareTo(b.start));
  for (final l in byArrival) {
    if (l.isYou || l.side != 0) continue;
    var left = 0, right = 0;
    for (final o in byArrival) {
      if (o.start > l.start) break;
      if (o == l || o.side == 0 || !o.aliveAt(l.start)) continue;
      o.side < 0 ? left++ : right++;
    }
    l.side = left < right ? -1 : 1;
  }
  final lastWithYou = <String, double>{};
  for (final c in couples) {
    if (c.a == you.id || c.b == you.id) {
      final o = c.other(you.id);
      lastWithYou[o] = math.max(lastWithYou[o] ?? double.negativeInfinity, c.to);
    }
  }
  double ringAt(LinePerson l, double t) {
    final last = lastWithYou[l.id];
    if (last == null || t < last) return l.ring;
    // After the last partnership, an ex moves outward.
    final d = distApart[l.id];
    return d != null && d.isFinite ? math.max(d, 1.5) : 5;
  }

  // The time range: back to the oldest person, but no more than three
  // generations above you.
  var floorT = youLine.start - 4;
  var level = {you.id};
  for (var g = 0; g < 3; g++) {
    level = {
      for (final id in level) ...?parentsOf[id],
    };
    final withPartners = {
      ...level,
      for (final c in couples)
        if (level.contains(c.a)) c.b else if (level.contains(c.b)) c.a,
    };
    for (final id in withPartners) {
      floorT = math.min(floorT, lines[id]!.start);
    }
  }
  var minT = youLine.start - 4;
  for (final l in lines.values) {
    minT = math.min(minT, math.max(l.start, floorT));
  }

  // Memories: a bead on the line of everyone in the entry, or on your own
  // when it was just you.
  final mems = <LineMemory>[];
  for (final e in entries.reversed) {
    final others = [for (final id in e.people) if (id != you.id && lines.containsKey(id)) id];
    for (final id in others.isEmpty ? [you.id] : others) {
      final l = lines[id]!;
      final t = e.t.clamp(l.start, l.end ?? nowT).toDouble();
      mems.add(LineMemory(entryId: e.id, who: id, at: math.min(e.t, nowT), t: t, when: e.date.label, text: e.text.trim()));
    }
  }
  // Oldest first, and those of one moment as the diary has them.
  final order = {for (final (i, m) in mems.indexed) m: i};
  mems.sort((a, b) => a.at == b.at ? order[a]!.compareTo(order[b]!) : a.at.compareTo(b.at));
  if (mems.isNotEmpty) minT = math.min(minT, math.max(mems.first.t - 1, floorT));
  minT = math.min(minT.floorToDouble(), nowT - 2);

  // Lanes, moment by moment -------------------------------------------------

  const step = .05;
  final t0 = ((minT - 40) / step).floorToDouble() * step;
  final n = ((nowT + .2 - t0) / step).ceil() + 1;
  int idx(double t) => ((t - t0) / step).round().clamp(0, n - 1);

  final all = lines.values.toList();
  final raw = <String, Float32List>{for (final l in all) l.id: Float32List(n)..fillRange(0, n, double.nan)};
  // Room opens in the year before someone arrives, so their line starts in
  // a gap that's ready rather than squeezing in beside a neighbour.
  const opens = 1.2;
  double presence(LinePerson l, double t) => _ease((t - l.start + opens) / opens) * (l.end == null ? 1 : 1 - _ease((t - l.end!) / 2));
  final couplesByStart = [...couples]..sort((a, b) => a.from.compareTo(b.from));

  for (var i = 0; i < n; i++) {
    final t = t0 + i * step;
    final taken = <String>{};
    final units = <_Unit>[];
    for (final c in couplesByStart) {
      if (!c.togetherAt(t) || taken.contains(c.a) || taken.contains(c.b)) continue;
      final a = lines[c.a]!, b = lines[c.b]!;
      if (!a.aliveAt(t) || !b.aliveAt(t)) continue;
      taken
        ..add(c.a)
        ..add(c.b);
      if (a.isYou || b.isYou) {
        raw[c.a]![i] = 0;
        raw[c.b]![i] = 0;
        continue;
      }
      final ra = ringAt(a, t), rb = ringAt(b, t);
      final lead = ra < rb || (ra == rb && a.start <= b.start) ? a : b;
      units.add(_Unit([a, b], lead.side, math.min(ra, rb), lead.start, lead.id, math.max(presence(a, t), presence(b, t))));
    }
    for (final l in all) {
      if (l.isYou || taken.contains(l.id) || t < l.start - opens || (l.end != null && t > l.end! + 2)) continue;
      units.add(_Unit([l], l.side, ringAt(l, t), l.start, l.id, presence(l, t)));
    }
    units.sort((x, y) {
      final r = x.ring.compareTo(y.ring);
      if (r != 0) return r;
      final s = x.start.compareTo(y.start);
      return s != 0 ? s : x.id.compareTo(y.id);
    });
    var left = 0.0, right = 0.0;
    for (final u in units) {
      final lane = u.side < 0 ? -(1 + left) : 1 + right;
      for (final l in u.members) {
        if (t >= l.start - 1e-9 && (l.end == null || t <= l.end! + 1e-9)) raw[l.id]![i] = lane;
      }
      if (u.side < 0) {
        left += u.presence;
      } else {
        right += u.presence;
      }
    }
    if (youLine.aliveAt(t)) raw[you.id]![i] = 0;
  }

  // Ease each line along time so it glides instead of stepping, then let
  // children grow out of their parents' lines.
  const w = 14; // samples either side: .7 of a year
  for (final l in all) {
    final r = raw[l.id]!;
    var i0 = 0;
    while (i0 < n && r[i0].isNaN) {
      i0++;
    }
    var i1 = n - 1;
    while (i1 >= i0 && r[i1].isNaN) {
      i1--;
    }
    if (i0 > i1) {
      l._lanes = Float32List.fromList([0]);
      l._i0 = idx(l.start);
    } else {
      var seg = Float32List.sublistView(r, i0, i1 + 1);
      for (var k = 1; k < seg.length; k++) {
        if (seg[k].isNaN) seg[k] = seg[k - 1];
      }
      if (!l.isYou) seg = _blur(_blur(seg, w), w);
      l._lanes = Float32List.fromList(seg);
      l._i0 = i0;
    }
    l
      .._t0 = t0
      .._step = step;
  }
  for (final l in byArrival) {
    final from = [
      for (final id in parentsOf[l.id] ?? const <String>[])
        if (lines[id]!.start < l.start && lines[id]!.aliveAt(l.start)) lines[id]!,
    ];
    if (from.isEmpty || l._lanes.length < 2) continue;
    // Out of the parents' line at once, then easing into its own lane, so a
    // baby of a few months already has a line (and a name) of its own.
    final span = (1.2 / step).round();
    for (var k = 0; k <= span && k < l._lanes.length; k++) {
      final t = t0 + (l._i0 + k) * step;
      final p = from.map((f) => f.lane(t)).reduce((a, b) => a + b) / from.length;
      final v = 1 - k / span, u = 1 - v * v;
      l._lanes[k] = p * (1 - u) + l._lanes[k] * u;
    }
  }

  final extentMin = Float32List(n), extentMax = Float32List(n);
  for (var i = 0; i < n; i++) {
    final t = t0 + i * step;
    var lo = 0.0, hi = 0.0;
    for (final l in all) {
      if (!l.aliveAt(t)) continue;
      final x = l.lane(t);
      if (x < lo) lo = x;
      if (x > hi) hi = x;
    }
    extentMin[i] = lo;
    extentMax[i] = hi;
  }

  // Couples' first line is the one the other twines around.
  final placed = [
    for (final c in couples)
      () {
        final a = lines[c.a]!, b = lines[c.b]!;
        final aFirst = a.isYou || (!b.isYou && (a.ring < b.ring || (a.ring == b.ring && a.start <= b.start)));
        return aFirst ? c : LineCouple(a: c.b, b: c.a, from: c.from, to: c.to);
      }(),
  ];

  return LinesData(
    minT: minT,
    nowT: nowT,
    people: byArrival,
    memories: mems,
    youId: you.id,
    youStart: youLine.start,
    couples: placed,
    t0: t0,
    step: step,
    extentMin: extentMin,
    extentMax: extentMax,
  );
}

class _Unit {
  _Unit(this.members, this.side, this.ring, this.start, this.id, this.presence);

  final List<LinePerson> members;
  final int side;
  final double ring;
  final double start;
  final String id;
  final double presence;
}

/// A moving average over [r] samples either side, clamped at the ends.
Float32List _blur(Float32List a, int r) {
  final n = a.length;
  final sum = Float64List(n + 1);
  for (var i = 0; i < n; i++) {
    sum[i + 1] = sum[i] + a[i];
  }
  final out = Float32List(n);
  for (var i = 0; i < n; i++) {
    final lo = math.max(0, i - r), hi = math.min(n - 1, i + r);
    out[i] = (sum[hi + 1] - sum[lo]) / (hi - lo + 1);
  }
  return out;
}
