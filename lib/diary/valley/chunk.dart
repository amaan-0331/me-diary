import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Color;

import 'package:vector_math/vector_math.dart' as vm;

import '../model.dart';
import 'land.dart';

/// A mesh as plain numbers: made on another isolate, uploaded on this one.
class Shape {
  Shape(this.p, this.c, this.u, this.i, this.low, this.high);

  final Float32List p, c, u;
  final Uint32List i;
  final (double, double, double) low, high;

  bool get isEmpty => i.isEmpty;
}

class ShapeBuilder {
  final _p = <double>[], _c = <double>[], _i = <int>[];
  var _x0 = 1e9, _y0 = 1e9, _z0 = 1e9, _x1 = -1e9, _y1 = -1e9, _z1 = -1e9;

  /// How wide the pattern of cloud shadows is before it comes round again.
  static const sky = 120.0;

  int v(double x, double y, double z, vm.Vector3 k, [double alpha = 1]) {
    _p
      ..add(x)
      ..add(y)
      ..add(z);
    _c
      ..add(k.x)
      ..add(k.y)
      ..add(k.z)
      ..add(alpha);
    if (x < _x0) _x0 = x;
    if (x > _x1) _x1 = x;
    if (y < _y0) _y0 = y;
    if (y > _y1) _y1 = y;
    if (z < _z0) _z0 = z;
    if (z > _z1) _z1 = z;
    return _p.length ~/ 3 - 1;
  }

  void tri(int a, int b, int c) => _i
    ..add(a)
    ..add(b)
    ..add(c);

  void quad(int a, int b, int d, int e) {
    tri(a, b, d);
    tri(b, e, d);
  }

  Float32List _under() {
    final n = _p.length ~/ 3, u = Float32List(n * 2);
    for (var i = 0; i < n; i++) {
      u
        ..[i * 2] = _p[i * 3] / sky
        ..[i * 2 + 1] = _p[i * 3 + 2] / sky;
    }
    return u;
  }

  Shape build() => Shape(Float32List.fromList(_p), Float32List.fromList(_c), _under(), Uint32List.fromList(_i), (_x0, _y0, _z0), (_x1, _y1, _z1));
}

/// How the land is lit, and whether one person is picked out.
class Look {
  const Look(this.hour, [this.only]);

  final Hour hour;
  final String? only;

  @override
  bool operator ==(Object other) => other is Look && other.hour == hour && other.only == only;

  @override
  int get hashCode => Object.hash(hour, only);
}

/// The light of an hour, worked out once: colours are baked into the land,
/// so nothing has to be lit while it's drawn.
class Shade {
  Shade(this.light)
      : _d = vm.Vector3(light.dir.$1, light.dir.$2, light.dir.$3)..normalize(),
        _sun = lin(light.sun) * 1.25,
        _shade = lin(light.shade);

  final Light light;
  final vm.Vector3 _d, _sun, _shade;

  /// With [holds], that much of the light is plain light of the same strength.
  vm.Vector3 of(vm.Vector3 b, double nx, double ny, double nz, [double boost = 1, double holds = 0]) {
    final l = math.sqrt(nx * nx + ny * ny + nz * nz), y = ny / l;
    final d = (nx * _d.x + ny * _d.y + nz * _d.z) / l * .75 + .25, k = d <= 0 ? 0.0 : math.pow(d, 1.2).toDouble(), f = .55 + .45 * y;
    final r = _sun.x * k + _shade.x * f, g = _sun.y * k + _shade.y * f, u = _sun.z * k + _shade.z * f, plain = (r + g + u) / 3;
    double lit(double v) => (v + (plain - v) * holds) * boost;
    return vm.Vector3(b.x * lit(r), b.y * lit(g), b.z * lit(u));
  }

  vm.Vector3 ground(ValleyMap m, vm.Vector3 b, double x, double z, [double boost = 1, double holds = 0]) {
    const e = .8;
    return of(b, m.ground(x - e, z) - m.ground(x + e, z), 2 * e, m.ground(x, z - e) - m.ground(x, z + e), boost, holds);
  }
}

/// One stretch of the valley, [size] deep.
class Chunk {
  Chunk(this.index, this.land, this.mist, this.fallow, this.plain, this.fields, this.paths, this.edges, this.stands, this.crops, this.casts, this.pools, this.crowns, this.trees, this.lanterns);

  static const size = 48.0;

  /// Chunk 0 runs from z = 0 on to -[size]; chunk -1 came before it.
  static int at(double z) => (-z / size).floor();
  static double near(int i) => -i * size;

  final int index;
  final Shape land, fields, paths, stands;

  /// The haze over the far end of the valley ahead.
  final Shape mist;

  /// The days between, furrow by furrow, and what's enough of them further off.
  final Shape fallow, plain;

  /// The sides of the paths, which only show close by.
  final Shape edges;

  /// What grows in the fields, the shadows on the ground, and the light the
  /// lanterns lay on it.
  final Shape crops, casts, pools;

  /// The trees of big days and where they stand, each on its own so that it
  /// can move in the wind.
  final List<(double, double, double, Shape)> crowns;

  /// x, y, z, turn, width, height of each tree.
  final Float32List trees;

  /// x, y, z and brightness of each lantern.
  final Float32List lanterns;
}

/// Shapes the valley's pieces for one [map] and one [look].
class Shaper {
  Shaper(this.map, this.look) : shade = Shade(lights[look.hour]!) {
    _plant();
  }

  final ValleyMap map;
  final Look look;
  final Shade shade;

  static final _xs = <double>[
    for (var x = -150.0; x < -36; x += 4) x,
    for (var x = -34.0; x <= 34; x += 2) x,
    for (var x = 38.0; x <= 150; x += 4) x,
  ];

  Chunk build(int index) {
    final z0 = Chunk.near(index), z1 = z0 - Chunk.size;
    final fields = _fields(z0, z1), trees = _trees(index, z0, z1);
    final edges = ShapeBuilder(), paths = _paths(z0, z1, edges);
    return Chunk(index, _land(z0), _mist(z0), _fallows.build(), _plains.build(), fields, paths, edges.build(), _stands(z0, z1), _crops.build(), _casts(z0, z1, trees), _pools(z0, z1), _crowns(z0, z1), trees, _lanterns(z0, z1));
  }

  bool _dim(Memory m) => look.only != null && !m.people.contains(look.only);

  /// A soft haze over the far end of the valley ahead, where it meets the
  /// hills.
  Shape _mist(double z0) {
    final a = ShapeBuilder(), first = lin(shade.light.first), glow = lin(shade.light.glow);
    if (map.beyond(z0 - Chunk.size) <= 90) return a.build();
    const rows = 12;
    final w = _xs.length;
    for (var j = 0; j <= rows; j++) {
      final z = z0 - j * Chunk.size / rows, s = map.beyond(z);
      for (final x in _xs) {
        a.v(x, map.ground(x, z) + .06, z, first + (glow - first) * smooth(150, 300, s), .86 * smooth(95, 250, s));
      }
      if (j == 0 || s <= 90) continue;
      for (var i = 0; i < w - 1; i++) {
        final k = (j - 1) * w + i;
        a.quad(k, k + 1, k + w, k + w + 1);
      }
    }
    return a.build();
  }

  // The wild land ahead ---------------------------------------------------------

  static final _meadow = lin(const Color(0xFF86A95E)), _wild = [for (final c in const [Color(0xFFF2C14E), Color(0xFFE77F67), Color(0xFF9B8AE0), Color(0xFFF6EBD2), Color(0xFFEE9DB5)]) lin(c)];

  /// Which flowers grow somewhere, and how thickly: they come in drifts.
  (int, double) _drift(double x, double z) {
    final k = noise(x * .075 + 60, z * .075), which = (noise(x * .03 + 17, z * .03 + 4) * 1.7 * _wild.length).floor() % _wild.length;
    return (which, smooth(.5, .72, k));
  }

  /// Grass and wild flowers, of every colour a day could be: nobody has
  /// planted anything here yet.
  void _wilds(double z0, double z1) {
    final a = _crops, light = shade.light;
    if (map.beyond(z1) < 0 || map.beyond(z0) > 74) return;
    vm.Vector3 paint(vm.Vector3 b, double k) => shade.of(b, 0, 1, 0, light.fields * k, light.holds * .7);
    final foot = paint(_meadow, .62), tip = paint(_meadow, 1.25), stem = paint(_meadow, .7);
    final heads = [for (final c in _wild) (paint(c, 1.5), paint(c, .95))];
    for (var i = (z1 / .82).ceil(); i * .82 < z0; i++) {
      for (var j = -32; j < 32; j++) {
        final r = hash(i, j), r2 = hash(j + 90, i), x = (j + r) * .92, z = i * .82 - r2 * .8, s = map.beyond(z);
        // Thinner the further off, where it no longer shows.
        if (s < 1.5 || hash(i + 7, j + 3) > .95 - .6 * smooth(22, 74, s) || _busy(x, z, .3)) continue;
        final y = map.ground(x, z) + .02, big = 1 + .9 * smooth(16, 60, s);
        final (which, thick) = _drift(x, z);
        void blade(double at, double lean, double wide, double tall, vm.Vector3 f, vm.Vector3 t) =>
            a.tri(a.v(x + at - wide, y, z, f), a.v(x + at + wide, y, z, f), a.v(x + at + lean, y + tall, z, t));
        if (r2 < thick * .8) {
          final h = (.36 + .3 * r) * big, w = (.085 + .05 * r) * big;
          final (top, under) = heads[r > .86 ? (which + 1) % heads.length : which];
          blade(0, 0, .02, h, stem, stem);
          final l = a.v(x - w, y + h, z, top), b = a.v(x, y + h - w * .7, z + .03, under), t = a.v(x, y + h + w * .85, z + .03, top), e = a.v(x + w, y + h, z, top);
          a
            ..tri(l, b, t)
            ..tri(t, b, e);
        } else {
          final h = (.26 + .3 * r) * big;
          blade(-.06, -.1, .035, h, foot, tip);
          blade(.05, .07, .035, h * 1.25, foot, tip);
        }
      }
    }
  }

  /// Trees in blossom, a few together, down in the valley ahead.
  void _blossoms(ShapeBuilder a, double z0, double z1) {
    for (var i = (z1 / 9).ceil(); i * 9 < z0; i++) {
      for (var j = -6; j < 6; j++) {
        final x = (j + hash(i, j + 200)) * 8.5, z = i * 9.0 - hash(j, i + 300) * 7, s = map.beyond(z);
        if (s < 26 || s > 215 || x.abs() < 6.5 - s * .02 || map.shore(x, z) < 1.22) continue;
        if (noise(x * .045 + 30, z * .045) < .52 || hash(i + 31, j) > .62) continue;
        final c = const [Color(0xFFF08BA6), Color(0xFF86B84A), Color(0xFFF0A63C), Color(0xFF5FA860)][(hash(i, j) * 4).floor()];
        landmark(a, shade, look.hour, Big.tree, c, vm.Vector3(x, map.ground(x, z) - .1, z), scale: .62 + .5 * hash(j + 5, i), holds: .85);
      }
    }
  }

  Shape _land(double z0) {
    final a = ShapeBuilder(), low = lin(const Color(0xFF7C8F63)), high = lin(const Color(0xFF8A7A86));
    const rows = 20;
    for (var j = 0; j <= rows; j++) {
      final z = z0 - j * Chunk.size / rows;
      for (final x in _xs) {
        final y = map.ground(x, z), k = smooth(6, 34, y);
        var c = low + (high - low) * k;
        final s = map.beyond(z);
        if (s > 0) {
          // A meadow, with the flowers too far off to see one by one.
          final (which, thick) = _drift(x, z);
          final green = _meadow + (high - _meadow) * (k * .8);
          c = c + (green + (_wild[which] - green) * (.5 * thick * smooth(18, 60, s) * smooth(44, 26, x.abs())) - c) * smooth(0, 9, s);
        }
        a.v(x, y, z, shade.ground(map, c, x, z, (.8 + .3 * noise(x * .3, z * .3)) * shade.light.soil));
      }
    }
    final w = _xs.length;
    for (var j = 0; j < rows; j++) {
      for (var i = 0; i < w - 1; i++) {
        final k = j * w + i;
        a.quad(k, k + 1, k + w, k + w + 1);
      }
    }
    return a.build();
  }

  // The floor is a patchwork: every entry is a planted strip in the colour of
  // how it felt, beside whoever was there; the days between are fallow.
  static const _cols = [-33.0, -27.0, -21.5, -17.0, -12.6, -8.2, -3.6, 0.8, 5.0, 9.6, 14.4, 19.5, 25.5, 32.0];
  static double _colX(int c, double z) => _cols[c] + math.sin(z * .035 + c) * 1.5 + math.sin(z * .09 + c * 2) * .5;
  static double _rowZ(int c, int r) => 22 - r * 4.6 - hash(c, 77) * 4 - hash(c, r) * 1.7;
  static int _rowAt(int c, double z) {
    var r = ((22 - z) / 4.6).floor() - 3;
    while (_rowZ(c, r + 1) >= z) {
      r++;
    }
    return r;
  }

  /// Who's planted where: several entries in one field share it in strips.
  final _planted = <(int, int), List<Memory>>{};
  void _plant() {
    for (final m in map.memories) {
      for (var c = 0; c < _cols.length - 1; c++) {
        if (m.fieldX < _colX(c, m.z) || m.fieldX > _colX(c + 1, m.z)) continue;
        (_planted[(c, _rowAt(c, m.z))] ??= []).add(m);
        break;
      }
    }
  }

  static const _fallow = [Color(0xFF7B8D68), Color(0xFF8C8C69), Color(0xFF6E8469), Color(0xFF928569), Color(0xFF849376)];
  static final _fallowLin = [for (final c in _fallow) lin(c)];

  Shape _fields(double z0, double z1) {
    final a = ShapeBuilder(), fields = lights[look.hour]!.fields;
    _crops = ShapeBuilder();
    _fallows = ShapeBuilder();
    _plains = ShapeBuilder();
    // The first days are bare land; the farm grows as the diary does.
    final settled = math.min(1.0, map.memories.length / 14);
    for (var c = 0; c < _cols.length - 1; c++) {
      for (var r = _rowAt(c, z0) - 1; ; r++) {
        final near = _rowZ(c, r);
        if (near <= z1) break;
        if (near > z0) continue;
        final here = _planted[(c, r)];
        // Nobody has farmed the land ahead yet.
        if (here == null && (settled == 0 || hash(c + 31, r) > settled * (1 - smooth(-4, 9, map.beyond(near))))) continue;
        final za = near - .22, zb = _rowZ(c, r + 1) + .22;
        if (here == null) {
          final soil = _fallowLin[(hash(c, r + 5) * _fallow.length).floor()], along = hash(r, c) > .5, k = shade.light.soil, holds = shade.light.holds * .6;
          _field(_fallows, c, za, zb, soil, along, k, .9 * k, 2, holds);
          _field(_plains, c, za, zb, soil, along, .95 * k, .95 * k, 2, holds, 1);
          continue;
        }
        final deep = (zb - za) / here.length;
        for (final (i, m) in here.indexed) {
          final dim = _dim(m), k = dim ? .5 : fields;
          final calm = m.color == straw || m.color.g > m.color.r * .8;
          _field(a, c, za + deep * i, za + deep * (i + 1) + (i < here.length - 1 ? .12 : 0), dim ? _fallowLin[2] : lin(m.color), here.length == 1 && calm, k * 1.12, k * .72, 3, dim ? 0 : shade.light.holds);
          if (!dim) _grow(c, za + deep * i, za + deep * (i + 1), m, here.length == 1 && calm);
        }
      }
    }
    _wilds(z0, z1);
    return a.build();
  }

  void _field(ShapeBuilder a, int c, double za, double zb, vm.Vector3 base, bool along, double even, double odd, int sub, [double holds = 0, int? strips]) {
    final nz = math.max(2, ((za - zb) / .44).round()), n = strips ?? (along ? 12 : nz);
    // Each furrow is its own strip, so the ribs stay crisp.
    for (var i = 0; i < n; i++) {
      final k = i.isOdd ? odd : even;
      int? l, r;
      for (var s = 0; s <= sub; s++) {
        int at(double u, double v) {
          final z = za + (zb - za) * v, xa = _colX(c, z) + .2, x = xa + (_colX(c + 1, z) - .2 - xa) * u;
          return a.v(x, map.ground(x, z) + .1, z, shade.ground(map, base, x, z, k, holds));
        }

        final nl = along ? at(i / n, s / sub) : at(s / sub, i / n), nr = along ? at((i + 1) / n, s / sub) : at(s / sub, (i + 1) / n);
        if (l != null) a.quad(l, r!, nl, nr);
        l = nl;
        r = nr;
      }
    }
  }

  // What grows ----------------------------------------------------------------

  var _crops = ShapeBuilder(), _fallows = ShapeBuilder(), _plains = ShapeBuilder();

  /// Rows of whatever a feeling grows, along the furrows and clear of every
  /// path. Each plant is two or three flat leaves: paper, like the rest.
  void _grow(int c, double za, double zb, Memory m, bool along) {
    final a = _crops, light = shade.light, base = lin(m.color), seed = (hashOf(m.id) * 9999).floor();
    vm.Vector3 paint(double k, [vm.Vector3? b]) => shade.of(b ?? base, 0, 1, 0, light.fields * k, light.holds);
    final low = paint(.62), high = paint(1.5), glow = light.pool * 1.5, warm = lin(const Color(0xFFFFB45E)), leaf = paint(.7, lin(const Color(0xFF5F8A58))), deep = za - zb;
    // It keeps its own colour, only warmer.
    vm.Vector3 lit(vm.Vector3 c, double by) => vm.Vector3(c.x * (1 + 2.6 * by * warm.x), c.y * (1 + 2.6 * by * warm.y), c.z * (1 + 2.6 * by * warm.z)) + warm * (by * .14);
    if (m.crop == null) {
      // Harvested: a few stooks, drying.
      for (var i = 0; i < 3 && deep > 1; i++) {
        final z = za - deep * (.2 + .3 * i), x = _colX(c, z) + (_colX(c + 1, z) - _colX(c, z)) * (.2 + .6 * hash(seed, i));
        if (_busy(x, z, .6)) continue;
        final y = map.ground(x, z) + .1;
        for (var k = 0; k < 5; k++) {
          final p = k / 5 * math.pi * 2, q = (k + 1) / 5 * math.pi * 2, col = shade.of(base, math.sin((p + q) / 2), .5, math.cos((p + q) / 2), light.fields * 1.1, light.holds);
          a.tri(a.v(x + math.sin(p) * .34, y, z + math.cos(p) * .34, col * .7), a.v(x + math.sin(q) * .34, y, z + math.cos(q) * .34, col * .7), a.v(x, y + .85, z, col * 1.15));
        }
      }
      return;
    }
    final rows = math.max(1, (deep / .62).floor()), cols = math.min(9, ((_colX(c + 1, za) - _colX(c, za) - .5) / .5).floor());
    for (var i = 0; i < rows; i++) {
      for (var j = 0; j < cols; j++) {
        final r = hash(seed + i * 17, j), r2 = hash(seed + j * 31, i + 9);
        final z = za - deep * (i + .5 + (along ? (r - .5) * .7 : 0)) / rows, xa = _colX(c, z) + .35, x = xa + (_colX(c + 1, z) - .35 - xa) * (j + .5 + (along ? 0 : (r - .5) * .7)) / cols;
        if (_busy(x, z, .25)) continue;
        // Whatever stands by a lantern is lit by it.
        final by = glow * math.exp(-((x - m.x) * (x - m.x) + (z - m.z) * (z - m.z)) / 5), foot = lit(low, by * .6), top = lit(high, by);
        final y = map.ground(x, z) + .08;
        void blade(double at, double lean, double wide, double tall, vm.Vector3 f, vm.Vector3 t) =>
            a.tri(a.v(x + at - wide, y, z, f), a.v(x + at + wide, y, z, f), a.v(x + at + lean, y + tall, z + (r2 - .5) * .1, t));
        switch (m.crop!) {
          case Crop.wheat:
            final h = .46 + .2 * r;
            blade(-.08, -.07, .035, h * .9, foot, top);
            blade(.05, .06, .04, h, foot, top);
            blade(.13, .16, .035, h * .8, foot, top);
          case Crop.clover:
            final h = .2 + .12 * r;
            blade(-.1, -.1, .07, h, foot, paint(1.2));
            blade(.08, .08, .08, h * 1.2, foot, paint(1.3));
          case Crop.lavender:
            final h = .42 + .16 * r;
            blade(0, 0, .02, h * .7, leaf, leaf);
            blade(-.07, -.05, .05, h, foot, top);
            blade(.08, .06, .05, h * .85, foot, top);
          case Crop.poppies:
            final h = .4 + .24 * r, w = .085 + .03 * r2;
            blade(0, 0, .02, h, leaf, leaf);
            if (r2 < .3) continue;
            final l = a.v(x - w, y + h, z, top), b = a.v(x, y + h - .06, z + .03, paint(.8)), t = a.v(x, y + h + .08, z + .03, top), e = a.v(x + w, y + h, z, top);
            a
              ..tri(l, b, t)
              ..tri(t, b, e);
        }
      }
    }
  }

  /// Something already stands at a place, or a path runs over it.
  bool _busy(double x, double z, double room) {
    for (final t in map.trails) {
      if (z < t.z0 || z > t.z1) continue;
      final i = ((z - t.z0) / Trail.step).round().clamp(0, t.x.length - 1);
      if ((t.x[i] - x).abs() < t.wide[i] + room) return true;
    }
    for (final (bx, bz, r) in _bigAt) {
      if ((bx - x) * (bx - x) + (bz - z) * (bz - z) < (r + room) * (r + room)) return true;
    }
    return false;
  }

  late final _bigAt = <(double, double, double)>[
    for (final m in map.memories)
      if (m.big case final b? when b != Big.arch)
        if (map.landmark(m) case (final x, final z)) (x, z, switch (b) { Big.pond => 2.7, Big.house => 1.9, _ => .8 }),
  ];

  // Shadows and light on the ground -------------------------------------------

  // Over the paths near you. On the hills the land is shaped more coarsely.
  double _over(double x, double z) => map.ground(x, z) + (x.abs() < 34 ? .27 : .5);

  /// A band along the ground, soft at its sides: a place, half as wide as it
  /// is, how soft and how dark at each step.
  void _band(ShapeBuilder a, vm.Vector3 k, List<(double, double, double, double, double)> at) {
    List<int>? last;
    for (final (i, (x, z, w, soft, dark)) in at.indexed) {
      final p = at[math.max(0, i - 1)], q = at[math.min(at.length - 1, i + 1)];
      var nx = -(q.$2 - p.$2), nz = q.$1 - p.$1;
      final l = math.max(1e-6, math.sqrt(nx * nx + nz * nz));
      nx /= l;
      nz /= l;
      int v(double by, double alpha) => a.v(x + nx * by, _over(x + nx * by, z + nz * by), z + nz * by, k, alpha);
      final now = [v(-w - soft, 0), v(-w, dark), v(w, dark), v(w + soft, 0)];
      if (last != null) {
        for (var s = 0; s < 3; s++) {
          a.quad(last[s], last[s + 1], now[s], now[s + 1]);
        }
      }
      last = now;
    }
  }

  /// A round patch: how strong it is from the middle out.
  void _patch(ShapeBuilder a, vm.Vector3 k, double x, double z, double r, List<double> alpha, [int n = 10]) {
    final mid = a.v(x, _over(x, z), z, k, alpha.first);
    List<int>? last;
    for (var j = 1; j < alpha.length; j++) {
      final q = r * j / (alpha.length - 1);
      final ring = [
        for (var i = 0; i < n; i++)
          () {
            final p = i / n * math.pi * 2, px = x + math.sin(p) * q, pz = z + math.cos(p) * q;
            return a.v(px, _over(px, pz), pz, k, alpha[j]);
          }(),
      ];
      for (var i = 0; i < n; i++) {
        final e = (i + 1) % n;
        last == null ? a.tri(mid, ring[i], ring[e]) : a.quad(last[i], last[e], ring[i], ring[e]);
      }
      last = ring;
    }
  }

  /// Every shadow, worked out once and laid on the ground: long when the sun
  /// is low, and softer the further it falls from what casts it.
  Shape _casts(double z0, double z1, Float32List trees) {
    final (sx, sz) = shade.light.shadow;
    final a = ShapeBuilder(), k = lin(shade.light.cast), dark = shade.light.cast.a, far = math.sqrt(sx * sx + sz * sz);
    // Along the shadow of something at x, z: how high, how wide, how dark.
    void cast(double x, double z, List<(double, double, double)> steps) => _band(a, k, [for (final (h, w, d) in steps) (x + sx * h, z + sz * h, w, .06 + .05 * h, dark * d)]);

    for (var i = 0; i < trees.length; i += 6) {
      final x = trees[i], z = trees[i + 2], w = trees[i + 4] * .85, tall = trees[i + 5] * 3.2;
      // Off the back of a hill no one sees it.
      if (x.abs() > 95) continue;
      cast(x, z, [(-w * .7 / far, w * .4, 0), (tall * .12, w * .85, 1), (tall * .55, w * .45, .8), (tall, .02, .35)]);
    }
    final (i0, i1) = map.between(z0, z1);
    for (var i = i0; i < i1; i++) {
      final m = map.memories[i];
      cast(m.x, m.z, const [(-.03, .05, 0), (0, .05, 1), (.62, .05, .9), (.66, .13, .9), (.95, .13, .75), (1, .1, 0)]);
      if (m.big == null) continue;
      final (x, z) = map.landmark(m);
      void under(double r) => _patch(a, k, x, z, r, [dark * .8, dark * .6, 0]);
      switch (m.big!) {
        case Big.tree:
          under(1.6);
          cast(x, z, const [(0, .34, .9), (1.4, .26, .8), (2.2, .24, 0)]);
          final deep = math.sqrt(1.7 * 1.7 + 2.3 * 2.3 / far / far);
          cast(x, z, [for (var s = 0; s <= 8; s++) (4.0 + deep * (s / 4 - 1), 2.3 * math.sqrt(math.max(0, 1 - (s / 4 - 1) * (s / 4 - 1))), s == 0 ? .8 : .85 - s * .035)]);
        case Big.tower:
          under(1.8);
          cast(x, z, const [(0, .85, 1), (2.6, .7, .9), (5.1, .52, .8), (5.2, .8, .8), (6.3, .5, .7), (7.1, .03, .5)]);
        case Big.house:
          under(2.6);
          final w = (1.25 * sz.abs() + 1.6 * sx.abs()) / far;
          cast(x, z, [(0, w, .9), (1.2, w, .85), (2.3, w * .35, .6)]);
        case Big.arch:
          const s = 1.75;
          _band(a, k, [
            for (final (px, h) in [(-2.28, 0.0), (-2.28, 1.0), for (var i = 0; i <= 12; i++) (-math.cos(i / 12 * math.pi) * 2.28, 1.7 + math.sin(i / 12 * math.pi) * 2.5), (2.28, 1.0), (2.28, 0.0)])
              (x + px * s + sx * h * s, z + sz * h * s, .3, .08 + .06 * h, dark * (.95 - .08 * h)),
          ]);
        case Big.pond:
          under(3.4);
      }
    }
    return a.build();
  }

  /// Light on the ground under every lantern, and around the days that
  /// mattered, so they're what you see first when it's dark.
  Shape _pools(double z0, double z1) {
    final a = ShapeBuilder(), much = shade.light.pool;
    if (much == 0) return a.build();
    final warm = lin(const Color(0xFFFFA550));
    final (i0, i1) = map.between(z0, z1);
    for (var i = i0; i < i1; i++) {
      final m = map.memories[i];
      if (_dim(m)) continue;
      // Close together they share the ground, or it would burn out.
      final (n0, n1) = map.between(m.z + 2.2, m.z - 2.2);
      final k = much / math.sqrt(math.max(1, n1 - n0));
      _patch(a, warm, m.x, m.z, 2.5, [k, k * .55, k * .2, 0]);
      if (m.big == null) continue;
      final (x, z) = map.landmark(m);
      _patch(a, lin(Color.lerp(m.color, const Color(0xFFFFB060), .7)!), x, z + 1, m.big == Big.arch ? 7 : 5.5, [much * .75, much * .5, much * .2, 0], 14);
    }
    return a.build();
  }

  /// The paths, and their sides into [e].
  Shape _paths(double z0, double z1, ShapeBuilder e) {
    final a = ShapeBuilder(), hour = look.hour;
    for (final t in map.trails) {
      if (t.z0 > z0 || t.z1 < z1) continue;
      final on = look.only == null || look.only == t.id || t.isYou;
      final c = lin(t.color) * (on ? (hour == Hour.day ? 1.05 : 1.0) : .16), broad = look.only == t.id ? 1.35 : 1.0;
      final i0 = math.max(0, ((z1 - t.z0) / Trail.step).floor()), i1 = math.min(t.x.length - 1, ((z0 - t.z0) / Trail.step).ceil());
      // Laid on the land with a side to it, not painted on.
      final side = c * .46 + shade._shade * .05, foot = side * .7;
      List<int>? last, lastSides;
      for (var i = i0; i <= i1; i++) {
        final x = t.x[i], z = t.z0 + i * Trail.step, w = t.wide[i] * broad, up = t.lift[i], out = w + .11 * math.min(1, w * 5);
        final yl = map.ground(x - w, z), yr = map.ground(x + w, z);
        final now = [a.v(x - w, yl + up, z, c), a.v(x + w, yr + up, z, c)];
        final sides = [e.v(x - out, yl + .1, z, foot), e.v(x - w, yl + up, z, side), e.v(x + w, yr + up, z, side), e.v(x + out, yr + .1, z, foot)];
        if (last != null) {
          a.quad(now[0], now[1], last[0], last[1]);
          for (final s in const [0, 2]) {
            e.quad(sides[s], sides[s + 1], lastSides![s], lastSides[s + 1]);
          }
        }
        lastSides = sides;
        last = now;
      }
    }
    return a.build();
  }

  Shape _stands(double z0, double z1) {
    final a = ShapeBuilder();
    final (i0, i1) = map.between(z0, z1);
    for (var i = i0; i < i1; i++) {
      final m = map.memories[i];
      if (m.big == null || m.big == Big.tree) continue;
      final (x, z) = map.landmark(m);
      landmark(a, shade, look.hour, m.big!, m.color, vm.Vector3(x, map.ground(x, z), z), dim: _dim(m));
    }
    _blossoms(a, z0, z1);
    return a.build();
  }

  List<(double, double, double, Shape)> _crowns(double z0, double z1) {
    final (i0, i1) = map.between(z0, z1);
    final out = <(double, double, double, Shape)>[];
    for (var i = i0; i < i1; i++) {
      final m = map.memories[i];
      if (m.big != Big.tree) continue;
      final (x, z) = map.landmark(m);
      final a = ShapeBuilder();
      landmark(a, shade, look.hour, Big.tree, m.color, vm.Vector3.zero(), dim: _dim(m));
      out.add((x, map.ground(x, z), z, a.build()));
    }
    return out;
  }

  Float32List _trees(int index, double z0, double z1) {
    final r = math.Random(index * 7919 + 8), out = <double>[];
    for (var k = 0; k < 300; k++) {
      final side = r.nextBool() ? 1 : -1, x = side * (35 + math.pow(r.nextDouble(), 1.6) * 80).toDouble(), z = z0 - r.nextDouble() * Chunk.size;
      final turn = r.nextDouble() * 6, s = .8 + r.nextDouble() * 1.3, tall = s * (1 + r.nextDouble() * .5);
      if (noise(x * .06 + 40, z * .06) < .47 || map.shore(x, z) < 1.2) continue;
      out.addAll([x, map.ground(x, z) - .2, z, turn, s, tall]);
    }
    final (i0, i1) = map.between(z0, z1);
    for (var i = i0; i < i1; i++) {
      final m = map.memories[i];
      if (hashOf(m.id, 3) < .6) continue;
      final x = m.fieldX + (m.fieldX < 0 ? -1.5 : 1.5), z = m.z - 1.6, s = .5 + hashOf(m.id, 9) * .4;
      if ((x - map.ownX(z)).abs() < 7) continue;
      out.addAll([x, map.ground(x, z), z, 0, s, s]);
    }
    // The way in to a day that mattered closes in between trees, and opens
    // again as you get there.
    for (var i = i0; i < i1; i++) {
      final m = map.memories[i];
      if (m.big == null || _dim(m)) continue;
      final (_, n1) = map.between(m.z + 15, m.z);
      if ([for (var k = i + 1; k < n1; k++) map.memories[k]].any((o) => o.big != null)) continue;
      for (var k = 0; k < 6; k++) {
        final side = k.isEven ? 1 : -1, r = hashOf(m.id, 20 + k), z = m.z + 8.2 + (k ~/ 2) * 2.1 + r * .8, x = map.ownX(z) + side * (3.5 + .5 * hashOf(m.id, 30 + k));
        if (_busy(x, z, .75)) continue;
        out.addAll([x, map.ground(x, z) - .1, z, r * 6, .5 + r * .1, 1.25 + r * .5]);
      }
    }
    return Float32List.fromList(out);
  }

  Float32List _lanterns(double z0, double z1) {
    final (i0, i1) = map.between(z0, z1);
    final out = Float32List((i1 - i0) * 4);
    for (var i = i0; i < i1; i++) {
      final m = map.memories[i], o = (i - i0) * 4;
      out
        ..[o] = m.x
        ..[o + 1] = map.ground(m.x, m.z) + .75
        ..[o + 2] = m.z
        ..[o + 3] = _dim(m) ? .3 : 1;
    }
    return out;
  }
}

/// The days that mattered stand up out of the valley, so you can find your
/// way by them.
void landmark(ShapeBuilder a, Shade shade, Hour hour, Big kind, Color color, vm.Vector3 o, {bool dim = false, double scale = 1, double holds = 0}) {
  // The arch is tall and wide enough to walk through.
  final size = kind == Big.arch ? 1.75 : scale, dark = hour != Hour.day, own = (dark ? .3 : .12), all = dim ? .45 : (holds > 0 && hour == Hour.night ? .5 : 1.0);
  final tint = shade._shade, cool = .5 * (1 - holds), sky = tint * (3 / (tint.x + tint.y + tint.z)) * cool + vm.Vector3.all(1 - cool);
  final (foot, top) = switch (kind) { Big.tree => (1.6, 6.0), Big.arch => (0.0, 3.4), Big.house => (0.0, 2.2), Big.tower => (0.0, 5.0), Big.pond => (-1.0, .2) };
  void face(List<List<double>> q, List<double> n, Color c, [double boost = 1, bool glow = false]) {
    // They face you with the sun behind them, so they carry some light of
    // their own or they'd be black shapes: the cool light of the sky, so the
    // side in shade is another colour and not only a darker one.
    final b = lin(c), k = (glow ? b * 1.1 : shade.of(b, n[0], n[1], n[2], boost, holds) + (vm.Vector3(b.x * sky.x, b.y * sky.y, b.z * sky.z) * (own * boost))) * all;
    // Darker towards the ground, where less of the sky gets in.
    final v = [for (final p in q) a.v(o.x + p[0] * size, o.y + p[1] * size, o.z + p[2] * size, glow ? k : k * (.7 + .42 * smooth(foot, top, p[1])))];
    for (var i = 1; i < v.length - 1; i++) {
      a.tri(v[0], v[i], v[i + 1]);
    }
  }

  void post(double x, double z, double y0, double y1, double r0, double r1, Color c, {int n = 6, bool glow = false}) {
    for (var i = 0; i < n; i++) {
      final p = i / n * math.pi * 2, q = (i + 1) / n * math.pi * 2, m = (p + q) / 2;
      face([
        [x + math.sin(p) * r0, y0, z + math.cos(p) * r0],
        [x + math.sin(q) * r0, y0, z + math.cos(q) * r0],
        [x + math.sin(q) * r1, y1, z + math.cos(q) * r1],
        [x + math.sin(p) * r1, y1, z + math.cos(p) * r1],
      ], [math.sin(m), .2, math.cos(m)], c, 1, glow);
    }
  }

  void blob(double x, double y, double z, double r, Color c, [double boost = 1]) {
    const n = 7, m = 4;
    List<double> at(int i, int j) {
      final p = i / n * math.pi * 2 + j * .4, q = j / m * math.pi;
      return [math.sin(q) * math.sin(p), math.cos(q), math.sin(q) * math.cos(p)];
    }

    for (var j = 0; j < m; j++) {
      for (var i = 0; i < n; i++) {
        final k = [at(i, j), at(i, j + 1), at(i + 1, j + 1), at(i + 1, j)];
        final nn = [for (var d = 0; d < 3; d++) k.fold(0.0, (s, p) => s + p[d])];
        face([for (final p in k) [x + p[0] * r, y + p[1] * r * .86, z + p[2] * r]], [nn[0], nn[1] + .3, nn[2]], c, boost);
      }
    }
  }

  const wood = Color(0xFF7A5A54), stone = Color(0xFFC9B8B4), lit = Color(0xFFFFD58A);
  switch (kind) {
    case Big.tree:
      // A big day's is in blossom; a wild one is its own colour.
      final c = Color.lerp(color, const Color(0xFFFFB7C0), holds > 0 ? .08 : .45)!;
      post(0, 0, 0, 2.9, .34, .2, wood);
      for (final (x, y, z, r) in const [(0.0, 4.6, 0.0, 1.75), (-1.25, 3.7, .3, 1.25), (1.3, 3.8, .1, 1.3), (.2, 3.6, 1.0, 1.15), (.1, 3.7, -1.1, 1.2)]) {
        blob(x, y, z, r, c, 1.15);
      }
    case Big.arch:
      const n = 14;
      final other = Color.lerp(color, const Color(0xFFFFFFFF), .12)!;
      (double, double) p(double k) => (-math.cos(k * math.pi) * 2.3, 1.7 + math.sin(k * math.pi) * 2.5);
      for (var i = 0; i < n; i++) {
        final (x0, y0) = p(i / n);
        final (x1, y1) = p((i + 1) / n);
        final c = i < n / 2 ? ownPath : other;
        for (final (dz, nz) in const [(.22, 1.0), (-.22, -1.0)]) {
          face([[x0 * .9, y0 - .1, dz], [x1 * .9, y1 - .1, dz], [x1 * 1.08, y1 + .16, dz], [x0 * 1.08, y0 + .16, dz]], [0, .3, nz], c, 1.1);
        }
        face([[x0 * 1.08, y0 + .16, .22], [x1 * 1.08, y1 + .16, .22], [x1 * 1.08, y1 + .16, -.22], [x0 * 1.08, y0 + .16, -.22]], [x0 + x1, 2, 0], c, 1.2);
        face([[x0 * .9, y0 - .1, .22], [x1 * .9, y1 - .1, .22], [x1 * .9, y1 - .1, -.22], [x0 * .9, y0 - .1, -.22]], [-(x0 + x1), -1, 0], c, .8);
        if (i.isEven) blob(x0 * 1.02, y0 + .05, .2, .24, i % 4 == 0 ? const Color(0xFFF7A9B8) : lit, 1.2);
      }
      post(-2.28, 0, 0, 1.75, .24, .2, ownPath);
      post(2.28, 0, 0, 1.75, .24, .2, other);
    case Big.house:
      const wall = Color(0xFFD9C3B4), roof = Color(0xFF8A4650);
      const w = 1.15, d = 1.5, h = 1.25, t = 2.25, e = .22;
      face([[-w, 0, d], [w, 0, d], [w, h, d], [0, t, d], [-w, h, d]], [0, 0, 1], wall, 1.1);
      face([[w, 0, d], [w, 0, -d], [w, h, -d], [w, h, d]], [1, 0, 0], wall);
      face([[-w, 0, -d], [-w, 0, d], [-w, h, d], [-w, h, -d]], [-1, 0, 0], wall);
      face([[w + e, h - .2, d + e], [w + e, h - .2, -d - e], [0, t + .08, -d - e], [0, t + .08, d + e]], [1, 1, 0], roof);
      face([[-w - e, h - .2, -d - e], [-w - e, h - .2, d + e], [0, t + .08, d + e], [0, t + .08, -d - e]], [-1, 1, 0], roof, 1.2);
      face([[-.72, .5, d + .03], [-.12, .5, d + .03], [-.12, 1.1, d + .03], [-.72, 1.1, d + .03]], [0, 0, 1], lit, 1, true);
      face([[.25, 0, d + .03], [.75, 0, d + .03], [.75, 1, d + .03], [.25, 1, d + .03]], [0, 0, 1], const Color(0xFF5A3540));
    case Big.tower:
      post(0, 0, 0, 5.2, .85, .52, stone, n: 8);
      post(0, 0, 5.2, 5.4, .8, .8, wood, n: 8);
      post(0, 0, 5.4, 6.3, .42, .42, lit, n: 8, glow: true);
      post(0, 0, 6.3, 7.1, .74, .02, color, n: 8);
    case Big.pond:
      const n = 18;
      List<double> ring(int i, double r, double y) {
        final p = i / n * math.pi * 2, q = r * (1 + .1 * math.sin(p * 3));
        return [math.sin(p) * q, y, math.cos(p) * q * .8];
      }
      final water = Color.lerp(shade.light.horizon, const Color(0xFF86A9E8), .45)!;
      for (var i = 0; i < n; i++) {
        face([const [0, .2, 0], ring(i, 1.9, .2), ring(i + 1, 1.9, .2)], [0, 1, 0], water, 1, true);
        face([ring(i, 1.9, .21), ring(i, 2.3, .3), ring(i + 1, 2.3, .3), ring(i + 1, 1.9, .21)], [0, 1, .2], stone);
        face([ring(i, 2.3, .3), ring(i, 2.6, -.5), ring(i + 1, 2.6, -.5), ring(i + 1, 2.3, .3)], [0, .4, 1], stone, .8);
      }
      for (final (x, z) in const [(-.7, .3), (.5, -.4), (.2, .7)]) {
        post(x, z, .2, .42, .12, .1, ownPath, glow: true);
      }
  }
}

/// A small fire beside today, to sit at and talk things through: its wood and
/// stones, or with [flames] only what burns, which moves.
void campfire(ShapeBuilder a, Shade shade, vm.Vector3 o, {bool flames = false}) {
  void prism(List<double> from, List<double> to, double r, Color c, {bool glow = false}) {
    final d = vm.Vector3(to[0] - from[0], to[1] - from[1], to[2] - from[2])..normalize();
    final s = d.cross(vm.Vector3(0, 1, .01))..normalize(), u = s.cross(d);
    for (var i = 0; i < 5; i++) {
      final p = i / 5 * math.pi * 2, q = (i + 1) / 5 * math.pi * 2;
      final n0 = s * math.cos(p) + u * math.sin(p), n1 = s * math.cos(q) + u * math.sin(q), n = n0 + n1, b = lin(c);
      final k = glow ? b * 1.1 : shade.of(b, n.x, n.y, n.z) + b * .3;
      int at(List<double> e, vm.Vector3 w, double r) => a.v(o.x + e[0] + w.x * r, o.y + e[1] + w.y * r, o.z + e[2] + w.z * r, k);
      a.quad(at(from, n0, r), at(from, n1, r), at(to, n0, glow ? 0 : r), at(to, n1, glow ? 0 : r));
    }
  }

  if (flames) {
    prism([0, .12, 0], [.03, 1.0, 0], .2, const Color(0xFFFF9A4D), glow: true);
    prism([.05, .1, .1], [-.05, .68, .12], .13, const Color(0xFFFFD58A), glow: true);
    return;
  }
  const wood = Color(0xFF7A5140);
  for (var i = 0; i < 5; i++) {
    final p = i / 5 * math.pi * 2 + .4;
    prism([math.cos(p) * .62, .08, math.sin(p) * .62], [math.cos(p) * -.05, .42, math.sin(p) * -.05], .085, wood);
  }
  for (var i = 0; i < 9; i++) {
    final p = i / 9 * math.pi * 2, x = math.cos(p) * .95, z = math.sin(p) * .95;
    prism([x, .02, z], [x, .2, z], .15, const Color(0xFFB9A8A6));
  }
}
