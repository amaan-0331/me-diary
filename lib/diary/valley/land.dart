import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Color;

import 'package:vector_math/vector_math.dart' as vm;

import '../lines/layout.dart';
import '../model.dart';
import '../store.dart';

/// The diary as a valley: where everything in it lies. Time runs away from
/// you, the way you look: what came after a memory is ahead of it, up to
/// today, where the land lies open and wild. Each memory gets its own stretch of
/// land and empty years get less, so one step is always about as long, however
/// far apart two memories are.
///
/// Plain data and maths with no GPU in it: the land is shaped on another
/// isolate, a [Chunk] at a time (see world.dart).

double smooth(double a, double b, double v) {
  final k = ((v - a) / (b - a)).clamp(0.0, 1.0);
  return k * k * (3 - 2 * k);
}

double hash(int a, int b) {
  final s = math.sin(a * 127.1 + b * 311.7) * 43758.5453;
  return s - s.floorToDouble();
}

/// The same number for the same words, every time.
double hashOf(String s, [int salt = 0]) {
  var h = 2166136261 ^ salt;
  for (final c in s.codeUnits) {
    h = ((h ^ c) * 16777619) & 0xFFFFFFFF;
  }
  return h / 4294967296;
}

double noise(double x, double z) {
  final xi = x.floor(), zi = z.floor();
  final u = smooth(0, 1, x - xi), v = smooth(0, 1, z - zi);
  final a = hash(xi, zi), b = hash(xi + 1, zi), c = hash(xi, zi + 1), d = hash(xi + 1, zi + 1);
  return a + (b - a) * u + (c - a) * v + (a - b - c + d) * u * v;
}

enum Hour {
  day('Day'),
  dusk('Sunset'),
  night('Night');

  const Hour(this.label);

  final String label;

  /// The light outside, by the clock.
  static Hour at(DateTime d) => d.hour >= 7 && d.hour < 17
      ? day
      : d.hour >= 5 && d.hour < 19
          ? dusk
          : night;
}

class Light {
  const Light(
    this.zenith,
    this.horizon,
    this.sun,
    this.shade,
    this.dir,
    this.fog,
    this.fogDensity,
    this.lamp,
    this.sunDisk,
    this.fields,
    this.stars,
    this.holds, {
    required this.soil,
    required this.cast,
    required this.reach,
    required this.pool,
    required this.cover,
    required this.cloud,
    required this.first,
    required this.glow,
  });

  final Color zenith, horizon, sun, shade, fog;
  final (double, double, double) dir;
  final double fogDensity, lamp, sunDisk, fields, stars;

  /// How far a feeling's colour holds against the colour of the light, from 0
  /// to 1: a low sun would turn calm green and heavy blue into the same grey.
  final double holds;

  /// How much light bare land gets: enough for a shadow to show on it.
  final double soil;

  /// The colour of a shadow, as strong as it gets: never black.
  final Color cast;

  /// How long a shadow may be, for each unit of height. A sun this low would
  /// draw them right across the valley.
  final double reach;

  /// How much light a lantern lays on the ground, and how dark a passing
  /// cloud's shadow is.
  final double pool, cover;
  final Color cloud;

  /// The haze far out in the valley ahead, and the light behind its hills:
  /// like the minutes before a sunrise, whatever the hour.
  final Color first, glow;

  /// Where the shadow of something one unit tall ends, from its foot.
  (double, double) get shadow {
    final x = -dir.$1 / dir.$2, z = -dir.$3 / dir.$2, k = math.min(1.0, reach / math.sqrt(x * x + z * z));
    return (x * k, z * k);
  }
}

const lights = {
  Hour.dusk: Light(Color(0xFF2B2466), Color(0xFFFFB27E), Color(0xFFFFCDA0), Color(0xFF75559C), (.1, .12, -.98), Color(0xFFC77796), .0042, 1, 5, 1.4, .28, .8,
      soil: 1.5, cast: Color(0x99240F4A), reach: 2.7, pool: .42, cover: .16, cloud: Color(0xFFFFC3A6), first: Color(0xFFC98A96), glow: Color(0xFFFFC796)),
  Hour.night: Light(Color(0xFF070A20), Color(0xFF39437F), Color(0xFF8FA0E0), Color(0xFF1C2150), (.4, .5, -.75), Color(0xFF2A3268), .0044, 1.25, 1.2, .62, 1, 0,
      soil: 1.25, cast: Color(0x99040619), reach: 1.7, pool: .6, cover: 0, cloud: Color(0xFF56629F), first: Color(0xFF2A3268), glow: Color(0xFF6A6AA6)),
  Hour.day: Light(Color(0xFF3F8AD2), Color(0xFFDDEFF6), Color(0xFFFFF4DA), Color(0xFF7699BE), (-.5, .7, -.4), Color(0xFFC7DEE8), .0042, .45, 6, 1.1, 0, 0,
      soil: 1.12, cast: Color(0x94142A55), reach: 1.3, pool: 0, cover: .26, cloud: Color(0xFFFFFFFF), first: Color(0xFFB9D3DC), glow: Color(0xFFE9F1EF)),
};

vm.Vector3 lin(Color c) {
  double f(double v) => v <= .04045 ? v / 12.92 : math.pow((v + .055) / 1.055, 2.4).toDouble();
  return vm.Vector3(f(c.r), f(c.g), f(c.b));
}

const _bright = Color(0xFFE9B23E), _easy = Color(0xFF3FA18D), _low = Color(0xFF4A74C9), _tense = Color(0xFFD5503F);

/// Harvested straw: an entry with no feeling on it.
const straw = Color(0xFFB89C62);

/// A feeling as a field: the feeling field's own corners, in deeper colours
/// that hold up as ground.
Color fieldColor(Feeling? f) {
  if (f == null) return straw;
  final x = ((f.x + 1) / 2).clamp(0.0, 1.0), y = ((f.y + 1) / 2).clamp(0.0, 1.0);
  // Plain mixing goes dull towards the middle, so push it back out a little.
  final c = Color.lerp(Color.lerp(_low, _easy, x), Color.lerp(_tense, _bright, x), y)!, g = (c.r + c.g + c.b) / 3;
  final d = math.max(math.max((c.r - g).abs(), (c.g - g).abs()), (c.b - g).abs()), k = d < .22 ? 1 + (.22 - d) * 3.2 : 1.0;
  double u(double v) => (g + (v - g) * k).clamp(0.0, 1.0);
  return Color.from(alpha: 1, red: u(c.r), green: u(c.g), blue: u(c.b));
}

/// What grows in a field, so a feeling has a shape as well as a colour. Hard
/// days grow something too.
enum Crop {
  wheat,
  clover,
  lavender,
  poppies;

  static Crop? of(Feeling? f) => f == null ? null : f.y >= 0 ? (f.x >= 0 ? wheat : poppies) : (f.x >= 0 ? clover : lavender);
}

/// Your own path: warm white, so it's never mistaken for anyone else's.
const ownPath = Color(0xFFFFF0D8);

/// One entry in the valley: a lantern beside your path, and its field beside
/// the path of whoever was there.
class Memory {
  const Memory({required this.id, required this.t, required this.z, required this.x, required this.fieldX, required this.color, required this.people, this.crop, this.big, this.weather});

  final String id;
  final double t, z, x, fieldX;
  final Color color;
  final List<String> people;

  /// None where no feeling was kept: a field already harvested.
  final Crop? crop;
  final Big? big;

  /// What the sky was doing, when that was kept with the entry.
  final String? weather;
}

/// Someone's path, sampled every [step] from [z0], where it has come to, back
/// to [z1], where it began.
class Trail {
  Trail(this.id, this.color, this.z0, this.x, this.lift, this.wide, {required this.isYou, required this.ended});

  static const step = .6;

  final String id;
  final Color color;
  final double z0;
  final Float32List x, lift, wide;
  final bool isYou;

  /// They have died: their path ends in a light that stays on.
  final bool ended;

  double get z1 => z0 + (x.length - 1) * step;

  double at(double z) {
    final u = ((z - z0) / step).clamp(0.0, x.length - 1.0), i = math.min(u.floor(), x.length - 2);
    return i < 0 ? x[0] : x[i] + (x[i + 1] - x[i]) * (u - i);
  }
}

/// Everything about where the valley's things are, for one state of the diary.
class ValleyMap {
  ValleyMap._(this.memories, this.trails, this._ts, this._zs, this.nowT, this.born, this.hasBirthday) {
    _softenTime();
  }

  /// Newest first, and so furthest ahead first.
  final List<Memory> memories;
  final List<Trail> trails;

  /// Time and place, oldest first.
  final List<double> _ts, _zs;
  final double nowT, born;
  final bool hasBirthday;

  double get todayZ => _zs.last;
  double get endZ => _zs.first;

  late final Map<String, Trail> trailOf = {for (final t in trails) t.id: t};
  late final Trail you = trails.firstWhere((t) => t.isYou);

  static const _perYear = 5.2, _perMemory = 1.75;

  /// Land for a stretch of time with nothing in it.
  static double _gap(double years) => years < 1.5 ? years * _perYear : 1.5 * _perYear + (years - 1.5) * 3.1;

  /// Lays out [store]. What was already in [before] stays where it was, so
  /// adding today's entry never shifts the ground.
  factory ValleyMap.of(DiaryStore store, {ValleyMap? before, DateTime? now}) {
    final lines = buildLines(store, now: now), nowT = lines.nowT;
    final entries = store.entries; // newest first
    final you = lines.byId[lines.youId]!;
    double when(Entry e) => math.min(e.t, nowT);
    final first = entries.isEmpty ? nowT : when(entries.last);
    final born = math.min(you.start, first - .3);
    // Along the way: today, every entry back, and the day it starts.
    final steps = <double>[];
    var last = nowT;
    for (final e in entries) {
      steps.add(_perMemory + _gap(last - when(e)));
      last = when(e);
    }
    steps.add((entries.isEmpty ? 0 : _perMemory) + _gap(last - born));
    // A young diary still gets a whole valley to grow into.
    final total = steps.fold(0.0, (a, b) => a + b), roomy = math.min(2.4, math.max(1.0, 190 / total));
    var z = 0.0;
    final at = <double>[
      for (final s in steps) z += s * roomy,
    ];
    at.last = math.max(at.last, 150);
    var today = 0.0;
    if (before != null) {
      final old = {for (final m in before.memories) m.id: m.z};
      final i = entries.indexWhere((e) => old.containsKey(e.id));
      if (i >= 0) {
        today = old[entries[i].id]! - at[i];
        for (var k = 0; k < at.length; k++) {
          at[k] += today;
        }
      }
    }
    final ts = <double>[], zs = <double>[];
    void put(double t, double zz) {
      if (zs.isNotEmpty && zz <= zs.last) return;
      ts.add(ts.isEmpty ? t : math.min(t, ts.last));
      zs.add(zz);
    }

    put(nowT, today);
    for (var i = 0; i < entries.length; i++) {
      put(when(entries[i]), at[i]);
    }
    put(born, at.last);

    final map = ValleyMap._([], [], ts.reversed.toList(), zs.reversed.toList(), nowT, born, store.you.since != null);
    map._layTrails(lines);
    for (var i = 0; i < entries.length; i++) {
      final e = entries[i], mz = at[i], own = map.ownX(mz), r = hashOf(e.id), r2 = hashOf(e.id, 7);
      final who = [for (final id in e.people) if (map.trailOf.containsKey(id) && id != lines.youId) id];
      final path = who.isEmpty ? null : map.trailOf[who.first]!.at(mz);
      // Beside you, on the side of whoever was there; on your own, either.
      final near = path == null || (path - own).abs() < 3.2, side = near ? (r < .5 ? -1 : 1) : (path < own ? -1 : 1);
      final x = own + side * (1.35 + r2 * .6);
      map.memories.add(Memory(
        id: e.id,
        t: when(e),
        z: mz,
        x: x,
        fieldX: near ? x + side * 2.4 : (path + side * (1.2 + r2 * 1.8)).clamp(-32.0, 31.0),
        color: fieldColor(e.feeling),
        people: who,
        crop: Crop.of(e.feeling),
        big: e.big,
        weather: e.weather?.condition,
      ));
    }
    return map;
  }

  /// Years run on a little past today, and back a little past the start.
  double zOf(double t) {
    if (t >= nowT) return todayZ - (t - nowT) * 12;
    if (t <= _ts.first) return endZ - (t - _ts.first) * 12;
    var a = 0, b = _ts.length - 1;
    while (b - a > 1) {
      final m = (a + b) >> 1;
      _ts[m] <= t ? a = m : b = m;
    }
    final span = _ts[b] - _ts[a];
    return span <= 0 ? _zs[a] : _zs[a] + (_zs[b] - _zs[a]) * (t - _ts[a]) / span;
  }

  double _timeAt(double z) {
    if (z <= todayZ) return nowT - (z - todayZ) / 12;
    if (z >= endZ) return _ts.first - (z - endZ) / 12;
    var a = 0, b = _zs.length - 1;
    while (b - a > 1) {
      final m = (a + b) >> 1;
      _zs[m] >= z ? a = m : b = m;
    }
    return _ts[a] + (_ts[b] - _ts[a]) * (z - _zs[a]) / (_zs[b] - _zs[a]);
  }

  // The paths bend by a softened time, so they stay smooth where memories
  // crowd together.
  double _soft0 = 0;
  List<double> _soft = const [];
  void _softenTime() {
    _soft0 = todayZ - 60;
    final n = ((endZ + 24 - _soft0) / .5).ceil() + 1;
    var t = List.generate(n, (i) => _timeAt(_soft0 + i * .5));
    for (var pass = 0; pass < 3; pass++) {
      const r = 11;
      final sum = Float64List(n + 1);
      for (var i = 0; i < n; i++) {
        sum[i + 1] = sum[i] + t[i];
      }
      t = List.generate(n, (i) {
        final k = math.min(r, math.min(i, n - 1 - i));
        return (sum[i + k + 1] - sum[i - k]) / (2 * k + 1);
      });
    }
    _soft = t;
  }

  double softT(double z) {
    final u = ((z - _soft0) / .5).clamp(0.0, _soft.length - 1.001), i = u.floor();
    return _soft[i] + (_soft[i + 1] - _soft[i]) * (u - i);
  }

  /// Your path, without the twist around whoever's beside you: what you walk.
  double ownX(double z) => _sway(z, 0);
  static double _sway(double z, double seed) => math.sin(z * .061 + seed * 6.283) * (seed == 0 ? .3 : .55) + math.sin(z * .024 + 1) * 1.1;

  /// How far past today the paths run before they stop.
  static const ahead = 10.0;

  /// How far a place is past today, where nothing is planted yet.
  double beyond(double z) => todayZ - z;

  /// The lake out in the valley ahead: 1 at its shore, less on the water.
  double shore(double x, double z) {
    final u = (x - 5) / 37, v = (beyond(z) - 128) / 41, turn = math.atan2(v, u);
    return math.sqrt(u * u + v * v) * (1 + .13 * math.sin(turn * 3 + 1) + .07 * math.sin(turn * 5));
  }

  static const lakeY = -15.5;

  /// Life's lines, laid on the ground: the same sides and distances.
  void _layTrails(LinesData d) {
    final gap = (29 / d.widest).clamp(1.9, 4.7);
    double lane(LinePerson p, double t) {
      final x = p.lane(t) * gap;
      return x.abs() <= 27 ? x : x.sign * (27 + 5 * (1 - math.exp(-(x.abs() - 27) / 5)));
    }

    final order = [for (final p in d.people) if (!p.isYou) p, d.byId[d.youId]!];
    for (final (rank, p) in order.indexed) {
      final from = math.max(p.isYou ? born : p.start, _ts.first - 1.4), to = p.end ?? nowT + ahead / 12;
      if (to <= from) continue;
      final z0 = zOf(to), z1 = zOf(from), n = math.max(2, ((z1 - z0) / Trail.step).ceil() + 1);
      final x = Float32List(n), lift = Float32List(n), wide = Float32List(n);
      for (var i = 0; i < n; i++) {
        final z = z0 + i * Trail.step, t = softT(z);
        var px = lane(p, t.clamp(p.start, p.end ?? nowT)), up = 0.0, sway = _sway(z, p.isYou ? 0 : p.seed);
        if (d.coupleAt(p.id, math.min(t, nowT)) case (final couple, final m)) {
          final lead = d.byId[couple.a];
          if (lead != null && lead != p) {
            sway = sway * (1 - m) + _sway(z, lead.isYou ? 0 : lead.seed) * m;
            px += (lane(lead, t.clamp(lead.start, lead.end ?? nowT)) - px) * m;
          }
          final s = p.id == couple.a ? -1.0 : 1.0, th = z * .55;
          px += s * .72 * m * math.sin(th);
          up = s * math.cos(th) * .05 * m;
        }
        var w = p.isYou ? .52 : .4;
        // A little past today they stop, rounded off.
        if (p.end == null) {
          final left = 1 - (i * Trail.step / 2.4).clamp(0.0, 1.0);
          w *= math.sqrt(1 - left * left);
        }
        // A path widens as it arrives; one nobody dated comes in slowly.
        final age = n - 1.0 - i;
        w *= p.dated || p.isYou ? .35 + .65 * smooth(0, 9, age) : .1 + .9 * smooth(0, 40, age);
        if (p.exit == Left.drifted) w *= 1 - .9 * smooth(26, 0, i.toDouble());
        x[i] = px + sway;
        lift[i] = .17 + (rank % 9) * .006 + up;
        wide[i] = w;
      }
      trails.add(Trail(p.id, p.isYou ? ownPath : p.color, z0, x, lift, wide, isYou: p.isYou, ended: p.exit == Left.passed));
    }
  }

  /// The lie of the land: a broad valley with hills on either side. Today is
  /// on the brow of it, and what's ahead lies open below, wider and deeper.
  double ground(double x, double z) {
    final s = todayZ - z, open = s <= 0 ? 0.0 : smooth(3, 92, s), a = x.abs() / (1 + .5 * open);
    var y = math.sin(z * .045) * 1.1 + math.sin(z * .021 + x * .03) * 1.5;
    if (a > 20) {
      final hills = smooth(24, 74, a) * 21 + smooth(60, 130, a) * 22 + ((noise(x * .055 + 9, z * .05) - .5) * 15 + (noise(x * .14, z * .13) - .5) * 4) * smooth(20, 52, a);
      y += hills * (1 + .25 * open);
    }
    if (open > 0) {
      y -= 14 * open;
      if (s > 60 && s < 200 && a < 60) {
        final r = shore(x, z);
        if (r < 1.5) y += (lakeY - 1.6 * (1 - smooth(.7, 1, r)) + 1.2 * smooth(.98, 1.5, r) - y) * smooth(1.5, 1.08, r);
      }
    }
    return y;
  }

  /// Where a big day's landmark stands.
  (double, double) landmark(Memory m) {
    final z = m.z - (m.big == Big.arch ? 1.2 : 2.6), own = ownX(z);
    return (m.big == Big.arch ? own : own + (m.x < own ? -1 : 1) * (m.big == Big.tree ? 4.6 : 3.7), z);
  }

  static double tall(Big b) => switch (b) { Big.tree => 6.4, Big.arch => 8, Big.house => 2.6, Big.tower => 7.2, Big.pond => 1.2 };

  /// The memories between two places, as a range into [memories]: the last of
  /// them is the nearest to you.
  (int, int) between(double near, double far) {
    int first(double z) {
      var a = 0, b = memories.length;
      while (a < b) {
        final m = (a + b) >> 1;
        memories[m].z <= z ? a = m + 1 : b = m;
      }
      return a;
    }

    return (first(far), first(near));
  }
}
