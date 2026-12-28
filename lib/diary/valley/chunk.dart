import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Color;

import 'package:vector_math/vector_math.dart' as vm;

import '../model.dart';
import 'land.dart';

/// A mesh as plain numbers: made on another isolate, uploaded on this one.
class Shape {
  Shape(this.p, this.c, this.i, this.low, this.high);

  final Float32List p, c;
  final Uint32List i;
  final (double, double, double) low, high;

  bool get isEmpty => i.isEmpty;
}

class ShapeBuilder {
  final _p = <double>[], _c = <double>[], _i = <int>[];
  var _x0 = 1e9, _y0 = 1e9, _z0 = 1e9, _x1 = -1e9, _y1 = -1e9, _z1 = -1e9;

  int v(double x, double y, double z, vm.Vector3 k) {
    _p
      ..add(x)
      ..add(y)
      ..add(z);
    _c
      ..add(k.x)
      ..add(k.y)
      ..add(k.z)
      ..add(1);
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

  Shape build() => Shape(Float32List.fromList(_p), Float32List.fromList(_c), Uint32List.fromList(_i), (_x0, _y0, _z0), (_x1, _y1, _z1));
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
  Chunk(this.index, this.land, this.fields, this.paths, this.stands, this.crowns, this.trees, this.lanterns);

  static const size = 48.0;

  /// Chunk 0 runs from z = 0 back to -[size]; chunk -1 is in front of it.
  static int at(double z) => (-z / size).floor();
  static double near(int i) => -i * size;

  final int index;
  final Shape land, fields, paths, stands;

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
    return Chunk(index, _land(z0), _fields(z0, z1), _paths(z0, z1), _stands(z0, z1), _crowns(z0, z1), _trees(index, z0, z1), _lanterns(z0, z1));
  }

  bool _dim(Memory m) => look.only != null && !m.people.contains(look.only);

  Shape _land(double z0) {
    final a = ShapeBuilder(), low = lin(const Color(0xFF7C8F63)), high = lin(const Color(0xFF8A7A86));
    const rows = 20;
    for (var j = 0; j <= rows; j++) {
      final z = z0 - j * Chunk.size / rows;
      for (final x in _xs) {
        final y = map.ground(x, z), k = smooth(6, 34, y);
        a.v(x, y, z, shade.ground(map, low + (high - low) * k, x, z, .8 + .3 * noise(x * .3, z * .3)));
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

  static const _fallow = [Color(0xFF6F8457), Color(0xFF8B8A58), Color(0xFF5F7A5C), Color(0xFF94805C), Color(0xFF7B8D6B)];
  static final _fallowLin = [for (final c in _fallow) lin(c)];

  Shape _fields(double z0, double z1) {
    final a = ShapeBuilder(), fields = lights[look.hour]!.fields;
    // The first days are bare land; the farm grows as the diary does.
    final settled = math.min(1.0, map.memories.length / 14);
    for (var c = 0; c < _cols.length - 1; c++) {
      for (var r = _rowAt(c, z0) - 1; ; r++) {
        final near = _rowZ(c, r);
        if (near <= z1) break;
        if (near > z0) continue;
        final here = _planted[(c, r)];
        if (here == null && (settled == 0 || hash(c + 31, r) > settled)) continue;
        final za = near - .22, zb = _rowZ(c, r + 1) + .22;
        if (here == null) {
          _field(a, c, za, zb, _fallowLin[(hash(c, r + 5) * _fallow.length).floor()], hash(r, c) > .5, 1, .86, 2, shade.light.holds * .6);
          continue;
        }
        final deep = (zb - za) / here.length;
        for (final (i, m) in here.indexed) {
          final dim = _dim(m), k = dim ? .5 : fields;
          final calm = m.color == straw || m.color.g > m.color.r * .8;
          _field(a, c, za + deep * i, za + deep * (i + 1) + (i < here.length - 1 ? .12 : 0), dim ? _fallowLin[2] : lin(m.color), here.length == 1 && calm, k * 1.12, k * .72, 3, dim ? 0 : shade.light.holds);
        }
      }
    }
    return a.build();
  }

  void _field(ShapeBuilder a, int c, double za, double zb, vm.Vector3 base, bool along, double even, double odd, int sub, [double holds = 0]) {
    final nz = math.max(2, ((za - zb) / .44).round()), n = along ? 12 : nz;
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

  Shape _paths(double z0, double z1) {
    final a = ShapeBuilder(), hour = look.hour;
    for (final t in map.trails) {
      if (t.z0 > z0 || t.z1 < z1) continue;
      final on = look.only == null || look.only == t.id || t.isYou;
      final c = lin(t.color) * (on ? (hour == Hour.day ? 1.05 : 1.0) : .16), broad = look.only == t.id ? 1.35 : 1.0;
      final i0 = math.max(0, ((z1 - t.z0) / Trail.step).floor()), i1 = math.min(t.x.length - 1, ((z0 - t.z0) / Trail.step).ceil());
      int? l, r;
      for (var i = i0; i <= i1; i++) {
        final x = t.x[i], z = t.z0 + i * Trail.step, w = t.wide[i] * broad, up = t.lift[i];
        final nl = a.v(x - w, map.ground(x - w, z) + up, z, c), nr = a.v(x + w, map.ground(x + w, z) + up, z, c);
        if (l != null) a.quad(nl, nr, l, r!);
        l = nl;
        r = nr;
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
      if (noise(x * .06 + 40, z * .06) < .47) continue;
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
void landmark(ShapeBuilder a, Shade shade, Hour hour, Big kind, Color color, vm.Vector3 o, {bool dim = false}) {
  // The arch is tall and wide enough to walk through.
  final size = kind == Big.arch ? 1.75 : 1.0, dark = hour != Hour.day, own = (dark ? .34 : .1), all = dim ? .45 : 1.0;
  void face(List<List<double>> q, List<double> n, Color c, [double boost = 1, bool glow = false]) {
    // They face you with the sun behind them, so they carry some light of
    // their own or they'd be black shapes.
    final b = lin(c), k = (glow ? b * 1.1 : shade.of(b, n[0], n[1], n[2], boost) + b * (own * boost)) * all;
    final v = [for (final p in q) a.v(o.x + p[0] * size, o.y + p[1] * size, o.z + p[2] * size, k)];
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
      final c = Color.lerp(color, const Color(0xFFFFB7C0), .45)!;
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
