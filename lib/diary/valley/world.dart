import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' show Color;

import 'package:flutter/foundation.dart';
import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import '../model.dart';
import 'air.dart';
import 'chunk.dart';
import 'land.dart';

/// Where you can stop: today, each memory going back, then where it begins.
/// With someone picked, only the memories they're in.
class Stop {
  const Stop(this.t, this.z, [this.memory]);

  final double t, z;
  final Memory? memory;
}

/// The valley on the graphics chip. Its land comes in chunks, shaped on
/// another isolate and swapped in when they're ready, so a long life costs
/// no more to draw than a short one.
class ValleyWorld {
  ValleyWorld(this._map, this._look, {required this.onReady}) {
    scene
      ..add(_root)
      ..renderScale = _scales[_scale];
    _sky();
    _far();
    _lights();
    _measure();
    _stops();
    _start();
  }

  /// Something new is ready to be drawn.
  final VoidCallback onReady;

  final scene = Scene();

  // How finely it's drawn ------------------------------------------------------

  /// Parts of the screen's own resolution. A steady picture matters more than
  /// the last bit of sharpness: at full size a mid-range phone (a Galaxy A55)
  /// draws 42 uneven pictures a second, at the first of these an even 60.
  static const _scales = [.7, .6, .5];

  /// Kept for as long as the app runs: what this phone can manage.
  static int _scale = 0;
  final _pace = Stopwatch()..start();
  int _since = 0, _drawn = 0, _heldBefore = 0;

  /// Told of every frame while you move. When the land can't keep up it's
  /// drawn a little less finely, and stays that way.
  void _keepPace(bool moving) {
    if (!moving) {
      // Only the air is stirring, drawn less often on purpose: that says
      // nothing about how fast this phone is.
      _since = _drawn = 0;
      _pace.reset();
      _heldBefore = scene.pacedFrameCount;
      return;
    }
    final now = _pace.elapsedMicroseconds, held = scene.pacedFrameCount;
    _pace.reset();
    // Just set off: the rest before it says nothing about how fast it goes.
    if (now > 100000) {
      _since = _drawn = 0;
    } else {
      _since += now;
      if (held == _heldBefore) _drawn++;
    }
    _heldBefore = held;
    if (_since < 1500000) return;
    final slow = _drawn * 1e6 / _since < 46;
    _since = _drawn = 0;
    if (slow && _scale < _scales.length - 1) scene.renderScale = _scales[++_scale];
  }
  final _root = Node();
  ValleyMap _map;
  ValleyMap get map => _map;
  Look _look;
  Look get look => _look;
  Light get light => lights[_look.hour]!;
  late Shade _shade = Shade(light);

  // The other isolate ---------------------------------------------------------

  Isolate? _isolate;
  SendPort? _to;
  final _from = ReceivePort();
  Shaper? _here;
  var _version = 0, _waiting = <int>{};
  bool _gone = false;

  Future<void> _start() async {
    _from.listen((m) {
      if (_gone) return;
      if (m is SendPort) {
        _to = m;
        _tell();
      } else if (m is (int, Chunk)) {
        if (m.$1 != _version) return;
        _waiting.remove(m.$2.index);
        _put(m.$2);
        _ask();
      }
    });
    try {
      _isolate = await Isolate.spawn(_work, _from.sendPort, debugName: 'valley');
      if (_gone) _isolate?.kill();
    } catch (_) {
      // No second isolate: shape it here, a piece at a time.
      _here = Shaper(_map, _look);
      _ask();
    }
  }

  static void _work(SendPort out) {
    final inbox = ReceivePort();
    out.send(inbox.sendPort);
    Shaper? s;
    var version = 0;
    inbox.listen((m) {
      if (m is (int, ValleyMap, Look)) {
        version = m.$1;
        s = Shaper(m.$2, m.$3);
      } else if (m is (int, int) && m.$1 == version) {
        out.send((version, s!.build(m.$2)));
      }
    });
  }

  void _tell() {
    _version++;
    _waiting = {};
    if (_here != null) _here = Shaper(_map, _look);
    _to?.send((_version, _map, _look));
    _ask();
  }

  // Chunks --------------------------------------------------------------------

  final _chunks = <int, (int version, Node node)>{};
  double _eye = 0;

  /// Everything near [z] has arrived in its latest form.
  bool ready(double z) => _chunks[Chunk.at(z)]?.$1 == _version;

  /// Asks for what's missing or out of date, nearest first, two at a time.
  void _ask() {
    if (_gone || (_to == null && _here == null) || _waiting.length >= 2) return;
    final near = Chunk.at(_eye + 14), far = math.min(Chunk.at(_eye - 385), Chunk.at(_map.endZ - 165));
    final middle = Chunk.at(_eye - 12);
    final wanted = [for (var i = near; i <= far; i++) if (_chunks[i]?.$1 != _version && !_waiting.contains(i)) i]
      ..sort((a, b) => (a - middle).abs().compareTo((b - middle).abs()));
    for (final i in wanted.take(2 - _waiting.length)) {
      _waiting.add(i);
      if (_to != null) {
        _to!.send((_version, i));
      } else {
        final v = _version;
        Timer.run(() {
          if (_gone || v != _version) return;
          _put(_here!.build(i));
          _waiting.remove(i);
          _ask();
        });
      }
    }
    for (final i in [for (final i in _chunks.keys) if (i < near - 1 || i > far + 2) i]) {
      _root.remove(_chunks.remove(i)!.$2);
      _living.remove(i);
    }
  }

  static var _upward = Float32List(0);
  static Float32List _up(int n) {
    if (_upward.length < n) {
      _upward = Float32List(n * 2 - n % 3);
      for (var i = 1; i < _upward.length; i += 3) {
        _upward[i] = 1;
      }
    }
    return Float32List.sublistView(_upward, 0, n);
  }

  /// One material for all the land in each layer, so the weather can dim it at
  /// once; and one for what shines by itself.
  final _ground = [for (var i = 0; i < 4; i++) UnlitMaterial()..depthLayer = i..doubleSided = true];
  final _pines = UnlitMaterial(), _lit = UnlitMaterial()..doubleSided = true;

  Node _mesh(Shape s, {int layer = 0, bool lit = false}) => Node(
        mesh: Mesh(
          MeshGeometry.fromArrays(
            positions: s.p,
            normals: _up(s.p.length),
            colors: s.c,
            indices: s.i,
            bounds: vm.Aabb3.minMax(vm.Vector3(s.low.$1, s.low.$2, s.low.$3), vm.Vector3(s.high.$1, s.high.$2, s.high.$3)),
            retainCpuData: false,
          ),
          lit ? _lit : _ground[layer],
        ),
      );

  void _put(Chunk c) {
    final node = Node(), living = _Living();
    for (final (s, layer) in [(c.land, 0), (c.stands, 0), (c.fields, 1), (c.paths, 2)]) {
      if (!s.isEmpty) node.add(_mesh(s, layer: layer));
    }
    for (final (x, y, z, s) in c.crowns) {
      final n = _mesh(s)..localTransform = vm.Matrix4.translationValues(x, y, z);
      living.crowns.add((x, y, z, n));
      node.add(n);
    }
    if (c.trees.isNotEmpty) {
      final m = living.pines = InstancedMesh(geometry: _pine(), material: _pines);
      for (var i = 0; i < c.trees.length; i += 6) {
        final t = c.trees;
        m.addInstance(vm.Matrix4.compose(vm.Vector3(t[i], t[i + 1], t[i + 2]), vm.Quaternion.axisAngle(vm.Vector3(0, 1, 0), t[i + 3]), vm.Vector3(t[i + 4], t[i + 5], t[i + 4])));
      }
      node.add(Node()..addComponent(InstancedMeshComponent(m)));
    }
    if (c.lanterns.isNotEmpty) {
      final m = living.lanterns = InstancedMesh(geometry: _lantern(), material: _lit);
      for (var i = 0; i < c.lanterns.length; i += 4) {
        final l = c.lanterns, k = l[i + 3];
        living.lampAt.add(l[i]);
        m.addInstance(vm.Matrix4.translation(vm.Vector3(l[i], l[i + 1], l[i + 2])), color: k == 1 ? null : vm.Vector4(k, k, k, 1));
      }
      node.add(Node()..addComponent(InstancedMeshComponent(m)));
    }
    final old = _chunks[c.index];
    if (old != null) _root.remove(old.$2);
    _root.add(node);
    _chunks[c.index] = (_version, node);
    _living[c.index] = living;
    onReady();
  }

  // Shared pieces, made once for each light -----------------------------------

  MeshGeometry? _pineGeometry, _lanternGeometry;

  static MeshGeometry _geometry(ShapeBuilder b) {
    final s = b.build();
    return MeshGeometry.fromArrays(positions: s.p, normals: Float32List.fromList(_up(s.p.length)), colors: s.c, indices: s.i, retainCpuData: false);
  }

  MeshGeometry _pine() => _pineGeometry ??= () {
        final a = ShapeBuilder(), base = lin(const Color(0xFF55806A));
        for (var tier = 0; tier < 3; tier++) {
          final y0 = .35 + tier * .75, y1 = y0 + 1.35, w = .85 - tier * .22;
          for (var k = 0; k < 6; k++) {
            final p0 = k * math.pi / 3, p1 = p0 + math.pi / 3, mid = p0 + math.pi / 6;
            final col = _shade.of(base, math.sin(mid), .5, math.cos(mid), .9 + tier * .08);
            a.tri(a.v(math.sin(p0) * w, y0, math.cos(p0) * w, col), a.v(math.sin(p1) * w, y0, math.cos(p1) * w, col), a.v(0, y1, 0, col));
          }
        }
        return _geometry(a);
      }();

  MeshGeometry _lantern() => _lanternGeometry ??= () {
        final a = ShapeBuilder();
        void box(double w, double y0, double y1, Color c, {bool glow = false}) {
          final b = lin(c);
          for (final (nx, nz) in const [(0.0, 1.0), (1.0, 0.0), (0.0, -1.0), (-1.0, 0.0)]) {
            final k = glow ? b : _shade.of(b, nx, .3, nz);
            final v = [for (final (u, y) in [(-1.0, y0), (1.0, y0), (1.0, y1), (-1.0, y1)]) a.v(nx * w + (nz != 0 ? u * w * nz : 0), y, nz * w - (nx != 0 ? u * w * nx : 0), k)];
            a
              ..tri(v[0], v[1], v[2])
              ..tri(v[0], v[2], v[3]);
          }
        }

        box(.025, -.85, -.13, const Color(0xFF5B4652));
        box(.1, -.13, .13, const Color(0xFFFFD79A), glow: true);
        box(.13, .13, .17, const Color(0xFF5B4652));
        return _geometry(a);
      }();

  void _sky() {
    final l = light;
    scene
      ..toneMapping = ToneMappingMode.linear
      ..skybox = Skybox(_dome = GradientSkySource(
        zenithColor: lin(l.zenith),
        horizonColor: lin(l.horizon),
        groundColor: lin(l.fog),
        sunDirection: vm.Vector3(l.dir.$1, l.dir.$2, l.dir.$3),
        sunColor: lin(l.sun) * l.sunDisk * .22,
        sunSharpness: _look.hour == Hour.night ? 2600 : 420,
      ));
    scene.fog
      ..enabled = true
      ..mode = FogMode.exponential
      ..color = lin(l.fog)
      ..density = l.fogDensity;
  }

  late GradientSkySource _dome;

  /// From above the haze thins out, so the land reads as a map.
  void haze(double up) => scene.fog.density = light.fogDensity * (1 + 6.5 * _air.sky.mist * (1 - up)) * (1 - .86 * up);

  // The air -------------------------------------------------------------------

  Air _air = Air();
  final _living = <int, _Living>{};

  /// The weather and the breeze for this frame, before [draw]. From above
  /// it's a map again, and the weather is left below.
  void feel(Air air, double z, double up) {
    _air = air;
    final l = light, g = air.sky.gloom * (1 - .8 * up);
    // Towards the grey of its own brightness, and darker.
    vm.Vector3 dull(Color c, double dark) {
      final k = lin(c), y = k.x * .3 + k.y * .55 + k.z * .15;
      return k + (vm.Vector3(y * .82, y * .94, y * 1.16) * dark - k) * (g * .86);
    }

    _dome
      ..zenithColor = dull(l.zenith, .8)
      ..horizonColor = dull(l.horizon, .5)
      ..groundColor = dull(l.fog, .62)
      ..sunColor = lin(l.sun) * (l.sunDisk * .22 * (1 - g));
    scene.fog.color = dull(l.fog, .62);
    haze(up);
    final dim = vm.Vector4(1 - .42 * g, 1 - .34 * g, 1 - .2 * g, 1);
    for (final m in [..._ground, _pines]) {
      m.baseColorFactor = dim;
    }
    _sway(z);
    _burn();
  }

  bool _swayed = false;
  static const _lampHigh = .85;
  double _lampLean(double x, double z) => _air.lean(x, z) * .06;

  /// Leans whatever is near enough for you to see it move.
  void _sway(double z) {
    if (_air.stir == 0 && !_swayed) return;
    _swayed = _air.stir > 0;
    for (var i = Chunk.at(z + 14); i <= Chunk.at(z - 62); i++) {
      final l = _living[i];
      if (l == null) continue;
      // A lean is what the y axis gives to x: feet stay where they are.
      l.pines?.updateInstanceTransforms((all) {
        for (final t in all) {
          final s = t.storage;
          s[4] = _air.lean(s[12], s[14]) * .035 * s[5];
        }
      }, recomputeWinding: false);
      if (l.lanterns case final m?) {
        m.updateInstanceTransforms((all) {
          for (final (k, t) in all.indexed) {
            final s = t.storage, x = l.lampAt[k], by = _lampLean(x, s[14]);
            s[4] = by;
            s[12] = x + by * _lampHigh;
          }
        }, recomputeWinding: false);
      }
      for (final (x, y, z, n) in l.crowns) {
        n.localTransform = vm.Matrix4.translationValues(x, y, z)..storage[4] = _air.lean(x, z) * .04;
      }
    }
  }

  // The far ridge: where the valley closes, wherever you are in it.
  Node? _ridge;
  void _far() {
    if (_ridge != null) _root.remove(_ridge!);
    final a = ShapeBuilder(), base = lin(const Color(0xFF8A7A86));
    int? l, h;
    for (var x = -230.0; x <= 230; x += 5) {
      final y = 15 + 22 * noise(x * .022 + 3, 7) + 9 * noise(x * .07, 3) + smooth(40, 150, x.abs()) * 26;
      final c = _shade.of(base, .15 * math.sin(x * .1), .7, .7);
      final nl = a.v(x, -14, 0, c), nh = a.v(x, y, -20, c);
      if (l != null) a.quad(l, nl, h!, nh);
      l = nl;
      h = nh;
    }
    _root.add(_ridge = _mesh(a.build()));
  }

  // Changes -------------------------------------------------------------------

  void show(ValleyMap map, Look look) {
    final relit = look.hour != _look.hour, moved = !identical(map, _map);
    if (!relit && !moved && look == _look) return;
    _map = map;
    _look = look;
    if (moved) _measure();
    if (relit) {
      _shade = Shade(light);
      _pineGeometry = _lanternGeometry = null;
      _sky();
      _far();
    }
    _stops();
    if (fire != null) sitting(true);
    _tell();
  }

  final stops = <Stop>[];
  final _stopOf = <String, int>{};

  /// Which lights are on, when you're looking for something.
  Set<String>? _match;
  bool _on(Memory m) => (_look.only == null || m.people.contains(_look.only)) && (_match == null || _match!.contains(m.id));

  void find(Set<String>? ids) {
    _match = ids;
    _stops();
  }

  void _stops() {
    stops
      ..clear()
      ..add(Stop(_map.nowT, _map.todayZ));
    for (final m in _map.memories) {
      if (_on(m)) stops.add(Stop(m.t, m.z, m));
    }
    stops.add(Stop(_map.born, math.min(_map.endZ, stops.last.z - 1)));
    _stopOf.clear();
    for (var i = 1; i < stops.length - 1; i++) {
      _stopOf[stops[i].memory!.id] = i;
    }
  }

  (int, double) _between(double u) {
    final i = u.floor().clamp(0, stops.length - 2);
    return (i, u - i);
  }

  double timeAt(double u) {
    final (i, k) = _between(u);
    return stops[i].t + (stops[i + 1].t - stops[i].t) * k;
  }

  double zAt(double u) {
    final (i, k) = _between(u);
    return stops[i].z + (stops[i + 1].z - stops[i].z) * k;
  }

  /// The nearest stop to a moment.
  int stopAt(double t) {
    var a = 0, b = stops.length - 1;
    while (b - a > 1) {
      final m = (a + b) >> 1;
      stops[m].t >= t ? a = m : b = m;
    }
    return stops[a].t - t < t - stops[b].t ? a : b;
  }

  /// Which stop an entry is, or -1.
  int indexOf(String id) => _stopOf[id] ?? -1;

  vm.Vector3 lanternOf(Memory m) => vm.Vector3(m.x, _map.ground(m.x, m.z) + .75, m.z);
  vm.Vector3 landmarkOf(Memory m) {
    final (x, z) = _map.landmark(m);
    return vm.Vector3(x, _map.ground(x, z), z);
  }

  // Today: a bare plot while you write, and the fire. -------------------------

  Node? _plot;

  /// Where the plot is: today, or a moment you went back to; null is today.
  double? plotZ;

  /// Which side of your path, -1 or 1: the side it will grow on.
  double plotSide = 1;
  vm.Vector3 get plot {
    final z = plotZ ?? _map.todayZ, x = _map.ownX(z) + 4 * plotSide;
    return vm.Vector3(x, _map.ground(x, z) + .3, z);
  }

  /// The plot in front of you: earth, or the colour you've given it.
  void sow(Color? color, Big? big) {
    unsow();
    final p = plot, a = ShapeBuilder(), b = lin(color ?? const Color(0xFF6B5A4E)), k = color == null ? .8 : light.fields;
    const n = 9;
    for (var i = 0; i < n; i++) {
      int at(double u, double v) {
        final x = p.x - 1.75 + 3.5 * u, z = p.z + 1.5 - 3.4 * v;
        return a.v(x, _map.ground(x, z) + .13, z, _shade.ground(_map, b, x, z, k * (i.isOdd ? .74 : 1.12)));
      }

      for (var s = 0; s < 4; s++) {
        a.quad(at(i / n, s / 4), at((i + 1) / n, s / 4), at(i / n, (s + 1) / 4), at((i + 1) / n, (s + 1) / 4));
      }
    }
    _root.add(_plot = Node()..add(_mesh(a.build(), layer: 3)));
    if (big != null) {
      final s = ShapeBuilder(), z = p.z - (big == Big.arch ? 1.2 : 2.6), x = big == Big.arch ? _map.ownX(z) : p.x;
      landmark(s, _shade, _look.hour, big, color ?? straw, vm.Vector3(x, _map.ground(x, z), z));
      _plot!.add(_mesh(s.build()));
    }
  }

  void unsow() {
    if (_plot != null) _root.remove(_plot!);
    _plot = null;
  }

  Node? _fire, _flames;
  vm.Vector3? fire;

  /// The fire to sit at and talk, when this phone can.
  void sitting(bool lit) {
    if (_fire != null) _root.remove(_fire!);
    _fire = _flames = null;
    fire = null;
    if (!lit) return;
    final z = _map.todayZ + 1.6, x = _map.ownX(z) - 2.35, o = vm.Vector3(x, _map.ground(x, z), z), a = ShapeBuilder();
    campfire(a, _shade, o);
    final b = ShapeBuilder();
    campfire(b, _shade, vm.Vector3.zero(), flames: true);
    _root.add(_fire = Node()
      ..add(_mesh(a.build()))
      ..add(_flames = _mesh(b.build(), lit: true)..localTransform = vm.Matrix4.translation(o)));
    fire = o;
  }

  /// How the fire burns just now, about 0.
  double get _flicker => _air.stir * (math.sin(_air.time * 7.3) * .5 + math.sin(_air.time * 12.1 + 1) * .3 + math.sin(_air.time * 19.7 + 2) * .2);

  void _burn() {
    if (_flames == null) return;
    final t = _air.time, k = _air.stir, f = _flicker;
    _flames!.localTransform = vm.Matrix4.translation(fire!)
      ..storage[0] = 1 - .1 * f
      ..storage[5] = 1 + .24 * f
      ..storage[4] = k * (.13 * math.sin(t * 3.1) + .07 * math.sin(t * 7.9))
      ..storage[6] = k * .08 * math.sin(t * 4.3 + 1);
  }

  // Glows ---------------------------------------------------------------------

  static const _stars = 190, _room = 1000;
  static Texture2D? _soft;
  static Texture2D get _glowTexture => _soft ??= () {
        const n = 64;
        final px = Uint8List(n * n * 4);
        for (var y = 0; y < n; y++) {
          for (var x = 0; x < n; x++) {
            final d = math.sqrt(math.pow(x - 31.5, 2) + math.pow(y - 31.5, 2)) / 31.5;
            final k = d >= 1 ? 0.0 : math.pow(1 - d, 2.4) * .5 + math.pow(math.max(0, 1 - d / .3), 1.5) * .7;
            final o = (y * n + x) * 4;
            px
              ..[o] = 255
              ..[o + 1] = 255
              ..[o + 2] = 255
              ..[o + 3] = (k.clamp(0.0, 1.0) * 255).round();
          }
        }
        return Texture2D.fromPixels(px, n, n);
      }();

  final _glow = BillboardGeometry(capacity: _room);

  /// Rain or snow around you.
  static const _drops = 560, _cool = Color(0xFFD3E0F6);
  final _fall = BillboardGeometry(capacity: _drops), _wet = SpriteMaterial(colorTexture: _glowTexture);

  void _lights() => _root..add(Node(mesh: Mesh(_fall, _wet)))..add(Node(mesh: Mesh(_glow, SpriteMaterial(colorTexture: _glowTexture)..blending = MaterialBlending.additive)));

  /// How high each lantern and field stands, worked out the first time it's
  /// near and then kept: the same few hundred are asked for on every frame.
  Float64List _high = Float64List(0), _low = Float64List(0);
  List<vm.Vector3?> _tint = const [];

  /// The lights at the end of a path, for everyone who has died.
  List<(vm.Vector3, vm.Vector3)> _ends = const [];

  void _measure() {
    final n = _map.memories.length;
    _high = Float64List(n)..fillRange(0, n, double.nan);
    _low = Float64List(n)..fillRange(0, n, double.nan);
    _tint = List.filled(n, null);
    _ends = [
      for (final t in _map.trails)
        if (t.ended) (vm.Vector3(t.x.last, _map.ground(t.x.last, t.z1) + .8, t.z1), lin(Color.lerp(t.color, const Color(0xFFFFFFFF), .5)!)),
    ];
  }

  static final _star = lin(const Color(0xFFFFF6E0)), _flame = lin(const Color(0xFFFFC46B)), _warm = lin(const Color(0xFFFFD08A)), _ember = lin(const Color(0xFFFF9A4D));

  /// The night sky: a direction, a size and a brightness each.
  static final _night = [
    for (var i = 0; i < _stars; i++)
      () {
        final a = hash(i, 1) * 2.6 - 1.3, e = .1 + hash(i, 2) * .9;
        return (math.sin(a) * math.cos(e) * 120, math.sin(e) * 120, -math.cos(a) * math.cos(e) * 120, hash(i, 3) > .9 ? 1.6 : .8, .35 + .65 * hash(i, 4));
      }(),
  ];

  // Written over for every light: the glows copy what they're given.
  final _spot = vm.Vector3.zero(), _paint = vm.Vector4.zero();

  /// Every light for one frame, seen from [eye] over [z]. [up] is how high
  /// you are, 0 to 1. [fresh] is a new entry's light coming on.
  void draw(double z, vm.Vector3 eye, {double up = 0, Memory? focus, double focused = 0, String? freshId, double fresh = 1, bool moving = true}) {
    _keepPace(moving);
    if ((_eye - z).abs() > 4 || _chunks.isEmpty) {
      _eye = z;
      _ask();
    }
    // The ridge keeps its distance until the real end of the valley is near.
    _ridge!.localTransform = vm.Matrix4.translation(vm.Vector3(0, 0, math.max(z - 322, _map.endZ - 96)));

    var n = 0;
    void put(double x, double y, double z, vm.Vector3 k, double size, double a) {
      if (n >= _room || a <= .004) return;
      final dx = x - eye.x, dy = y - eye.y, dz = z - eye.z, far = math.sqrt(dx * dx + dy * dy + dz * dz);
      size *= .3 + .7 * smooth(3, 34, far) + .5 * smooth(60, 200, far);
      _spot.setValues(x, y, z);
      _paint.setValues(k.x, k.y, k.z, a.clamp(0, 1));
      _glow.setInstance(n++, center: _spot, width: size, height: size, color: _paint);
    }

    final l = light, picky = _look.only != null || _match != null;
    // What you're at, and a trail of light to whoever was there.
    if (focus != null && focused > .02) {
      final at = lanternOf(focus);
      put(at.x, at.y, at.z, _warm, (5.5 + 4 * up) * focused, .95 * focused);
      for (final id in focus.people) {
        final t = _map.trailOf[id];
        if (t == null) continue;
        final x1 = t.at(focus.z), count = ((x1 - at.x).abs() / .85).clamp(3, 26).round(), c = lin(t.color);
        for (var i = 1; i <= count; i++) {
          final k = i / count, show = (focused * 1.6 - k * .6).clamp(0.0, 1.0), x = at.x + (x1 - at.x) * k;
          put(x, _map.ground(x, focus.z) + .3 + math.sin(k * math.pi) * .55, focus.z, c, (i == count ? 3.2 : .95) * (1 + up * 1.4), show * .95);
        }
      }
    }
    if (fire case final f?) {
      final k = _flicker;
      put(f.x, f.y + .5, f.z, _ember, 4.2 * (1 + .1 * k), l.lamp.clamp(.6, 1) * (.9 + .1 * k) * (1 - up));
      put(f.x, f.y + .35, f.z, _warm, 1.7 * (1 + .14 * k), .8 * (1 - up));
      // Sparks, going up and out.
      for (var i = 0; i < 7 && _air.stir > 0; i++) {
        final life = 1.7 + hash(i, 5), at = _air.time / life + hash(i, 6), k = at - at.floorToDouble(), turn = hash(i, at.floor()) * 6.3;
        put(f.x + math.sin(turn) * (.12 + k * .5) + k * .35 * _air.sky.wind, f.y + .5 + k * 2.1, f.z + math.cos(turn) * .3, _ember, .34 * (1 - k * .5), _air.stir * smooth(0, .15, k) * (1 - k) * (1 - up));
      }
    }
    // Someone who has died: their path ends in a light that stays on.
    for (final (p, c) in _ends) {
      if ((p.z - z).abs() <= 300) put(p.x, p.y, p.z, c, 3.4 * (1 + up), .9);
    }
    if (l.stars > 0 && up < 1) {
      for (final (x, y, z, size, k) in _night) {
        put(eye.x + x, eye.y + y, eye.z + z, _star, size, l.stars * k * (1 - up) * (1 - _air.sky.gloom));
      }
    }
    // Lanterns, nearest first: there's only so much room.
    final (a0, a1) = _map.between(z + 40, z - 300);
    for (var i = a0; i < a1 && n < _room - 1; i++) {
      final m = _map.memories[i], on = _on(m), isNew = m.id == freshId;
      var y = _high[i], a = (picky && on ? math.max(1.0, l.lamp) : l.lamp) * (on ? .95 : .04) * (identical(m, focus) ? 1 : 1 - .4 * focused);
      var size = 2.1 * (1 + up * .9) * (on && picky ? 1.5 + up * 1.6 : 1);
      if (y.isNaN) y = _high[i] = _map.ground(m.x, m.z) + .75;
      if (isNew) {
        y += (1 - fresh) * 2.4;
        size += 5 * math.sin(fresh * math.pi);
        a *= fresh;
      }
      put(m.x + _lampLean(m.x, m.z) * _lampHigh, y, m.z, _flame, size, a * (1 + .5 * _air.sky.gloom * (1 - up)));
      if (up <= .02) continue;
      if (_low[i].isNaN) _low[i] = _map.ground(m.fieldX, m.z) + .3;
      put(m.fieldX, _low[i], m.z, _tint[i] ??= lin(m.color), 2.6 * (on && picky ? 1.5 : 1), (on ? 1 : .15) * l.lamp * up * .8);
    }
    n = _splash(n, z, up);
    _glow.commit(n);
    _pour(eye, up);
  }

  /// Where the rain lands, near you: a small ring of light each, gone at once.
  int _splash(int n, double z, double up) {
    final wet = _air.sky.rain * _air.stir * (1 - up);
    if (wet < .02) return n;
    const life = .42;
    final k = lin(Color.lerp(light.horizon, _cool, .8)!), own = _map.ownX(z);
    for (var i = 0; i < 90 * wet && n < _room - 1; i++) {
      final at = _air.time / life + hash(i, 11), turn = at.floor(), p = at - turn;
      final x = own + (hash(i, turn) - .5) * 15, zz = z + 5 - hash(i + 500, turn) * 24;
      _spot.setValues(x, _map.ground(x, zz) + .24, zz);
      _paint.setValues(k.x, k.y, k.z, wet * .8 * (1 - p));
      _glow.setInstance(n++, center: _spot, width: .12 + p * .5, height: .05 + p * .1, color: _paint);
    }
    return n;
  }

  /// Rain and snow fall through a box that goes where you go. The drops
  /// themselves stay put in the valley, so you walk through them.
  void _pour(vm.Vector3 eye, double up) {
    final a = _air, rain = a.sky.rain * a.stir * (1 - up), snow = a.sky.snow * a.stir * (1 - up), falls = math.max(rain, snow);
    if (falls < .01) {
      if (_fall.instanceCount > 0) _fall.commit(0);
      return;
    }
    final wet = rain >= snow, wind = a.sky.wind;
    _fall.facing = wet ? BillboardFacing.velocityStretched : BillboardFacing.spherical;
    final vx = wet ? 1.9 * wind : .5 * wind, vy = wet ? -14.0 : -1.25;
    final c = lin(Color.lerp(light.horizon, wet ? _cool : const Color(0xFFFFFFFF), .8)!);
    // As wide as a phone held upright can see at the far end, and no more.
    const wide = 14.0, high = 21.0, deep = 25.0;
    double wrap(double v, double low, double span) => low + (v - low) - ((v - low) / span).floorToDouble() * span;
    final many = (_drops * falls).round().clamp(0, _drops);
    for (var i = 0; i < many; i++) {
      final fast = .8 + .4 * hash(i, 24), drift = wet ? 0.0 : math.sin(a.time * (.6 + hash(i, 25)) + i) * .5;
      final x = wrap(hash(i, 21) * wide + vx * a.time * fast + drift, eye.x - wide / 2, wide);
      final y = wrap(hash(i, 22) * high + vy * a.time * fast, eye.y - 9, high);
      final z = wrap(hash(i, 23) * deep, eye.z - deep - 1.6, deep);
      final far = eye.z - z, edge = smooth(1.6, 4, far) * smooth(deep + 1.6, deep - 6, far) * smooth(0, 3, y - eye.y + 9) * smooth(high, high - 3, y - eye.y + 9);
      _spot.setValues(x, y, z);
      _paint.setValues(c.x, c.y, c.z, math.min(1, falls * 1.4) * edge * (wet ? .72 : .9));
      final w = wet ? .016 + far * .0028 : .08 + .13 * hash(i, 26) + far * .004;
      _fall.setInstance(i, center: _spot, width: w, height: wet ? .55 + .5 * hash(i, 26) : w, color: _paint, velocity: _down..setValues(vx, vy, 0));
    }
    _fall.commit(many);
  }

  final _down = vm.Vector3.zero();

  /// One of everything a piece of land is drawn with, so the graphics chip
  /// can get ready for it before any has arrived.
  late final List<Node> samples = () {
    final pines = InstancedMesh(geometry: _pine(), material: UnlitMaterial())..addInstance(vm.Matrix4.identity());
    final lanterns = InstancedMesh(geometry: _lantern(), material: UnlitMaterial()..doubleSided = true)..addInstance(vm.Matrix4.identity());
    return [Node()..addComponent(InstancedMeshComponent(pines)), Node()..addComponent(InstancedMeshComponent(lanterns))];
  }();

  void dispose() {
    _gone = true;
    _from.close();
    _isolate?.kill();
  }
}

/// What moves in the wind on one stretch of land.
class _Living {
  InstancedMesh? pines, lanterns;

  /// Where each lantern stands when it's still.
  final lampAt = <double>[];
  final crowns = <(double, double, double, Node)>[];
}
