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
    _fill();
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
  int? _near;
  bool _wide = false;

  /// Everything near [z] has arrived in its latest form.
  bool ready(double z) => _chunks[Chunk.at(z)]?.$1 == _version;

  /// Asks for what's missing or out of date, nearest first, two at a time.
  void _ask() {
    if (_gone || (_to == null && _here == null) || _waiting.length >= 2) return;
    // From above you see the land you've come over as well.
    final near = Chunk.at(_eye + (_wide ? 78 : 14)), far = math.min(Chunk.at(_eye - 385), Chunk.at(_map.todayZ - 200));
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

  /// Near enough to tell one plant from another.
  bool _close(int i) => i >= Chunk.at(_eye + 20) && i <= Chunk.at(_eye - 90);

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
  final _ground = [for (var i = 0; i < 5; i++) UnlitMaterial()..depthLayer = i..doubleSided = true];
  final _pines = UnlitMaterial(), _lit = UnlitMaterial()..doubleSided = true;

  final _mist = UnlitMaterial()
    ..alphaMode = AlphaMode.blend
    ..doubleSided = true
    ..depthLayer = 1
    ..renderOrder = -4;

  final _water = UnlitMaterial()..doubleSided = true;

  /// What stands up from the land or behind it: no cloud's shadow on it.
  final _plain = UnlitMaterial()..doubleSided = true;

  /// Shadows, and over them the light of the lanterns.
  final _shadow = UnlitMaterial()
    ..alphaMode = AlphaMode.blend
    ..doubleSided = true
    ..depthLayer = 5
    ..renderOrder = -2;
  final _pool = UnlitMaterial()
    ..alphaMode = AlphaMode.blend
    ..blending = MaterialBlending.additive
    ..doubleSided = true
    ..depthLayer = 6
    ..renderOrder = -1;

  Node _mesh(Shape s, {int layer = 0, bool lit = false, UnlitMaterial? as}) => Node(
        mesh: Mesh(
          MeshGeometry.fromArrays(
            positions: s.p,
            normals: _up(s.p.length),
            colors: s.c,
            texCoords: s.u,
            indices: s.i,
            bounds: vm.Aabb3.minMax(vm.Vector3(s.low.$1, s.low.$2, s.low.$3), vm.Vector3(s.high.$1, s.high.$2, s.high.$3)),
            retainCpuData: false,
          ),
          as ?? (lit ? _lit : _ground[layer]),
        ),
      );

  void _put(Chunk c) {
    final node = Node(), living = _Living();
    for (final (s, layer) in [(c.land, 0), (c.fields, 2), (c.paths, 3)]) {
      if (!s.isEmpty) node.add(_mesh(s, layer: layer));
    }
    if (!c.mist.isEmpty) node.add(_mesh(c.mist, as: _mist));
    if (!c.stands.isEmpty) node.add(_mesh(c.stands, as: _plain));
    // What only shows close by, and what stands in for it further off: half
    // the work for the graphics chip, and no difference you can see.
    void only(bool near, Node n) {
      (near ? living.fine : living.rough).add(n);
      node.add(n);
    }

    for (final (s, m) in [(c.fallow, _ground[1]), (c.edges, _ground[3]), (c.casts, _shadow), (c.pools, _pool)]) {
      if (!s.isEmpty) only(true, _mesh(s, as: m));
    }
    if (!c.plain.isEmpty) only(false, _mesh(c.plain, layer: 1));
    if (!c.crops.isEmpty) {
      final z = Chunk.near(c.index) - Chunk.size / 2;
      living
        ..crops = _mesh(c.crops, as: _plain)
        ..foot = _map.ground(_map.ownX(z), z)
        ..middle = z;
      only(true, living.crops!);
    }
    for (final (x, y, z, s) in c.crowns) {
      final n = _mesh(s, as: _plain)..localTransform = vm.Matrix4.translationValues(x, y, z);
      living.crowns.add((x, y, z, n));
      node.add(n);
    }
    if (c.trees.isNotEmpty) {
      final m = living.pines = InstancedMesh(geometry: _pine(), material: _pines), far = InstancedMesh(geometry: _pine(far: true), material: _pines);
      for (var i = 0; i < c.trees.length; i += 6) {
        final t = c.trees;
        final at = vm.Matrix4.compose(vm.Vector3(t[i], t[i + 1], t[i + 2]), vm.Quaternion.axisAngle(vm.Vector3(0, 1, 0), t[i + 3]), vm.Vector3(t[i + 4], t[i + 5], t[i + 4]));
        m.addInstance(at);
        far.addInstance(at);
      }
      only(true, Node()..addComponent(InstancedMeshComponent(m)));
      only(false, Node()..addComponent(InstancedMeshComponent(far)));
    }
    living.near(_close(c.index));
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

  MeshGeometry? _pineGeometry, _farPineGeometry, _lanternGeometry;

  static MeshGeometry _geometry(ShapeBuilder b) {
    final s = b.build();
    return MeshGeometry.fromArrays(positions: s.p, normals: Float32List.fromList(_up(s.p.length)), colors: s.c, indices: s.i, retainCpuData: false);
  }

  /// Three tiers of branches; from far off, one shape as big.
  MeshGeometry _pine({bool far = false}) {
    MeshGeometry make() {
      final a = ShapeBuilder(), base = lin(const Color(0xFF55806A)), sides = far ? 5 : 6;
      for (var tier = 0; tier < (far ? 1 : 3); tier++) {
        final y0 = .35 + tier * .75, y1 = far ? 3.2 : y0 + 1.35, w = far ? .74 : .85 - tier * .22;
        for (var k = 0; k < sides; k++) {
          final p0 = k * 2 * math.pi / sides, p1 = p0 + 2 * math.pi / sides, mid = p0 + math.pi / sides;
          final col = _shade.of(base, math.sin(mid), .5, math.cos(mid), .9 + tier * .08);
          final low = col * (far ? .72 : .62 + tier * .12), tip = col * (far ? 1.24 : 1.12 + tier * .1);
          a.tri(a.v(math.sin(p0) * w, y0, math.cos(p0) * w, low), a.v(math.sin(p1) * w, y0, math.cos(p1) * w, low), a.v(0, y1, 0, tip));
        }
      }
      return _geometry(a);
    }

    return far ? _farPineGeometry ??= make() : _pineGeometry ??= make();
  }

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
        // Drawn a little higher than it shines from, clear of the hills.
        sunDirection: vm.Vector3(l.dir.$1, l.dir.$2 + (_look.hour == Hour.dusk ? .03 : 0), l.dir.$3),
        sunColor: lin(l.sun) * l.sunDisk * .22,
        sunSharpness: _look.hour == Hour.night ? 2600 : 420,
      ));
    scene.fog
      ..enabled = true
      ..mode = FogMode.exponential
      ..color = lin(l.fog);
    haze(0);
    final under = l.cover == 0 ? null : _covers[_look.hour] ??= _cover(l);
    for (final m in _ground) {
      m.baseColorTexture = under;
    }
  }

  /// The shadows of clouds, as a pattern that comes round again: soft patches
  /// with clear sky between them.
  static final _covers = <Hour, Texture2D>{};
  static Texture2D _cover(Light l) {
    const n = 128;
    final px = Uint8List(n * n * 4);
    double wave(int x, int y, int cells, int salt) {
      final u = x * cells / n, v = y * cells / n, a = u.floor(), b = v.floor(), p = smooth(0, 1, u - a), q = smooth(0, 1, v - b);
      double at(int i, int j) => hash((i % cells) + salt, (j % cells) + salt * 3);
      return (at(a, b) * (1 - p) + at(a + 1, b) * p) * (1 - q) + (at(a, b + 1) * (1 - p) + at(a + 1, b + 1) * p) * q;
    }

    for (var y = 0; y < n; y++) {
      for (var x = 0; x < n; x++) {
        final k = l.cover * smooth(.5, .64, wave(x, y, 4, 11) * .72 + wave(x, y, 9, 23) * .28), o = (y * n + x) * 4;
        // Blue is what's left when the sun is taken away.
        px
          ..[o] = (255 * (1 - k)).round()
          ..[o + 1] = (255 * (1 - k * .86)).round()
          ..[o + 2] = (255 * (1 - k * .55)).round()
          ..[o + 3] = 255;
      }
    }
    return Texture2D.fromPixels(px, n, n, sampling: const TextureSampling(maxAnisotropy: 1));
  }

  late GradientSkySource _dome;

  /// It lies low, so the tops of things stand clear of it: only real fog
  /// reaches higher. From above it thins out, so the land reads as a map.
  void haze(double up) => scene.fog
    ..density = light.fogDensity * (1 + .12 * (1 - up) + 6.5 * _air.sky.mist * (1 - up)) * (1 - .86 * up)
    ..heightFalloff = .03 * (1 - _air.sky.mist) * (1 - up);

  // The air -------------------------------------------------------------------

  Air _air = Air();
  final _living = <int, _Living>{};

  /// The weather and the breeze for this frame, before [draw]. From above
  /// it's a map again, and the weather is left below.
  void feel(Air air, double z, double up) {
    _air = air;
    final l = light, g = air.sky.gloom * (1 - .8 * up), near = _nearness(z);
    // Towards the grey of its own brightness, and darker.
    vm.Vector3 dull(Color c, double dark) {
      final k = lin(c), y = k.x * .3 + k.y * .55 + k.z * .15;
      return k + (vm.Vector3(y * .82, y * .94, y * 1.16) * dark - k) * (g * .86);
    }

    // In fog the sky goes too, or the hills would be cut out against it.
    final thick = air.sky.mist * (1 - up), zenith = dull(l.zenith, .8);
    // The nearer to today, the more of the first light there is ahead.
    final haze0 = dull(l.fog, .62) + (dull(l.first, .62) - dull(l.fog, .62)) * (.4 * near), horizon = dull(l.horizon, .5) + (dull(l.glow, .62) - dull(l.horizon, .5)) * (.6 * near);
    _dome
      ..zenithColor = zenith + (haze0 - zenith) * (.55 * thick)
      ..horizonColor = horizon + (haze0 - horizon) * math.min(1, 1.1 * thick)
      ..groundColor = haze0
      ..sunColor = lin(l.sun) * (l.sunDisk * .22 * (1 - g) * (1 - .8 * thick));
    scene.fog.color = haze0;
    haze(up);
    final dim = vm.Vector4(1 - .42 * g, 1 - .34 * g, 1 - .2 * g, 1);
    // From above the land steps back into the dark, so it's your life you see:
    // the paths, what was planted, the lights and the big days.
    final back = vm.Vector4(dim.x * (1 - .8 * up), dim.y * (1 - .82 * up), dim.z * (1 - .68 * up), 1);
    for (final (i, m) in _ground.indexed) {
      m.baseColorFactor = i < 2 ? back : dim;
    }
    _pines.baseColorFactor = back;
    _mist.baseColorFactor = back;
    _plain.baseColorFactor = dim;
    // Under a grey sky nothing has much of a shadow, and lamps look brighter.
    _shadow.baseColorFactor = vm.Vector4(1, 1, 1, 1 - .8 * g);
    _pool.baseColorFactor = vm.Vector4(1, 1, 1, (1 - up) * (1 + .25 * g));
    _water.baseColorFactor = dim;
    for (final m in _ground) {
      m.baseColorTextureTransform.offset.setValues(-_air.drift * 1.1 / ShapeBuilder.sky, -_air.drift * .35 / ShapeBuilder.sky);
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
      if (l.crops case final n? when n.visible) {
        // All at once, by a lean that leaves their feet about where they are.
        final by = _air.lean(0, l.middle) * .09;
        n.localTransform = vm.Matrix4.translationValues(-by * l.foot, 0, 0)..storage[4] = by;
      }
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

  // The far hills, where the valley closes wherever you are in it: three
  // ranges, each paler than the one before, with clouds between them.
  Node? _ridge;
  final _ranges = <(Node, double z, double sinks)>[];
  final _clouds = <(Node, double x, double y, double z, double pace)>[];

  void _far() {
    if (_ridge != null) _root.remove(_ridge!);
    final l = light, near = Color.lerp(const Color(0xFF6A6478), l.shade, .6)!, all = Node();
    _ranges.clear();
    void range(double z, double sinks, double pale, double step, double Function(double x) high) {
      final a = ShapeBuilder(), top = lin(Color.lerp(near, l.horizon, pale)!), foot = lin(l.fog);
      vm.Vector3 at(int i, int j) {
        final x = i * step + (j.isOdd ? step / 2 : 0) + (hash(i, j + 40) - .5) * step * .5, y = high(x);
        return switch (j) { 0 => vm.Vector3(x, -14, 26), 1 => vm.Vector3(x, y * (.5 + .16 * hash(i, 9)), 10 + 8 * hash(i, 5)), _ => vm.Vector3(x, y, 0) };
      }

      // Every face its own shade, like folded paper, and mist at its feet.
      void face(vm.Vector3 p, vm.Vector3 q, vm.Vector3 r, double most) {
        final n = (q - p).cross(r - p), up = (n.z < 0 ? -n : n)..normalize(), c = top * (.92 + .5 * up.x * light.dir.$1.sign + .16 * up.y);
        int v(vm.Vector3 o) => a.v(o.x, o.y, o.z, c + (foot - c) * (.7 * (1 - smooth(0, most, o.y))));
        a.tri(v(p), v(q), v(r));
      }

      final n = (300 / step).ceil();
      for (var i = -n; i < n; i++) {
        for (var j = 0; j < 2; j++) {
          final p = at(i, j), q = at(i + 1, j), r = at(i, j + 1), s = at(i + 1, j + 1), most = high(p.x) * .8;
          if (j.isEven) {
            face(p, q, r, most);
            face(q, s, r, most);
          } else {
            face(p, s, r, most);
            face(p, q, s, most);
          }
        }
      }
      final node = _mesh(a.build(), as: _plain);
      _ranges.add((node, z, sinks));
      all.add(node);
    }

    range(0, 20, 0, 11, (x) => 9 + 18 * noise(x * .022 + 3, 7) + 8 * noise(x * .07, 3) + smooth(40, 150, x.abs()) * 26);
    range(-110, 20, .4, 17, (x) => (22 + 26 * noise(x * .02 + 11, 5) + 14 * noise(x * .06, 8)) * (.5 + .5 * smooth(10, 95, (x - 34).abs())) + smooth(40, 200, x.abs()) * 34);
    range(-250, 16, .72, 24, (x) => (32 + 40 * noise(x * .017 + 6, 2) + 30 * noise(x * .045, 6)) * (.42 + .58 * smooth(12, 130, (x - 48).abs())) + smooth(50, 240, x.abs()) * 46);

    _clouds.clear();
    for (var i = 0; i < 7; i++) {
      final a = ShapeBuilder(), wide = 20 + 16 * hash(i, 61), puffs = 3 + (hash(i, 62) * 2.9).floor();
      for (var k = 0; k < puffs; k++) {
        final u = puffs == 1 ? 0.0 : k / (puffs - 1) * 2 - 1, r = wide * (.62 - .3 * u.abs()) * (.8 + .4 * hash(i, 70 + k));
        _puff(a, u * wide, r * .08, (hash(i, 80 + k) - .5) * 8, r);
      }
      final n = _mesh(a.build(), as: _plain);
      _clouds.add((n, hash(i, 63) * 620, 6 + (382 + 34 * i) * (.155 + .095 * hash(i, 64)), -60 - 34.0 * i, .8 + .5 * hash(i, 65)));
      all.add(n);
    }
    _root.add(_ridge = all);
  }

  /// One lump of a cloud, flat underneath.
  void _puff(ShapeBuilder a, double x, double y, double z, double r) {
    const n = 8, m = 4;
    final c = lin(light.cloud), under = lin(Color.lerp(light.cloud, light.shade, .5)!);
    vm.Vector3 at(int i, int j) {
      final p = i / n * math.pi * 2 + j * .4, q = j / m * math.pi, h = math.cos(q);
      return vm.Vector3(math.sin(q) * math.sin(p), h < 0 ? h * .16 : h * .62, math.sin(q) * math.cos(p) * .6);
    }

    for (var j = 0; j < m; j++) {
      for (var i = 0; i < n; i++) {
        final k = [at(i, j), at(i, j + 1), at(i + 1, j + 1), at(i + 1, j)], mid = (k[0] + k[1] + k[2] + k[3]);
        final col = under + (c - under) * smooth(-.1, .85, (mid.y + mid.x * light.dir.$1.sign * .3) / mid.length);
        final v = [for (final p in k) a.v(x + p.x * r, y + p.y * r, z + p.z * r, col)];
        a
          ..tri(v[0], v[1], v[2])
          ..tri(v[0], v[2], v[3]);
      }
    }
  }

  /// A few birds by day, over the fields ahead of you.
  late final List<Node> _birds = [
    for (var i = 0; i < 5; i++)
      () {
        final a = ShapeBuilder(), c = lin(const Color(0xFF3A3F63));
        for (final s in const [-1.0, 1.0]) {
          a.tri(a.v(0, 0, -.32, c), a.v(0, 0, .22, c), a.v(s * 1.05, .42, .12, c * 1.35));
        }
        final n = _mesh(a.build(), as: _plain)..visible = false;
        _root.add(n);
        return n;
      }(),
  ];

  void _fly(double z, double up) {
    final near = light.sunDisk > 2 ? _air.birds * (1 - up) : 0.0;
    for (final (i, n) in _birds.indexed) {
      n.visible = near > .01;
      if (!n.visible) continue;
      // Round and round, and away over the hills when they leave.
      final t = _air.time, k = smooth(0, 1, near), turn = t * .2 - i * .17 - (i.isEven ? 0 : .06), wide = 13 + i * .9;
      final x = _map.ownX(z - 48) + 5 + math.sin(turn) * wide, zz = z - 46 + math.cos(turn) * wide * .8 - (1 - k) * 210;
      final flap = math.sin(t * (7.5 + i * .4) + i * 2) * (.55 + .45 * math.sin(t * .7 + i));
      n.localTransform = vm.Matrix4.translationValues(x, 13 + i * .8 + (1 - k) * 26 + math.sin(t * .5 + i) * .8, zz)
        ..rotateY(turn + math.pi / 2)
        ..scaleByDouble(1, .35 + flap, 1, 1);
    }
  }

  // The valley ahead ------------------------------------------------------------

  Node? _lake;

  /// How near today is, 0 to 1: how much of the first light you see.
  double _nearness(double z) => 1 - smooth(12, 230, z - _map.todayZ);

  /// Still water, with the sky in it: brightest at the far shore.
  void _fill() {
    if (_lake != null) _root.remove(_lake!);
    final a = ShapeBuilder(), l = light, near = lin(Color.lerp(l.zenith, l.first, .45)!), far = lin(Color.lerp(l.glow, l.horizon, .4)!), mid = _map.todayZ - 128;
    int at(double turn, double r) {
      final x = 5 + math.cos(turn) * 37 * r, z = mid - math.sin(turn) * 41 * r, k = smooth(82, 172, _map.beyond(z));
      return a.v(x, ValleyMap.lakeY, z, near + (far - near) * k);
    }

    const n = 48, rings = 5;
    // Out under the bank, wherever the shore is.
    List<int>? last;
    for (var j = 0; j <= rings; j++) {
      final ring = [for (var i = 0; i < n; i++) at(i / n * math.pi * 2, 1.3 * j / rings)];
      if (last != null) {
        for (var i = 0; i < n; i++) {
          final e = (i + 1) % n;
          a.quad(last[i], last[e], ring[i], ring[e]);
        }
      }
      last = ring;
    }
    _root.add(_lake = _mesh(a.build(), as: _water));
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
      _pineGeometry = _farPineGeometry = _lanternGeometry = null;
      _sky();
      _far();
    }
    _stops();
    if (moved || relit) _fill();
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
    stops.add(Stop(_map.born, math.max(_map.endZ, stops.last.z + 1)));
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
    _root.add(_plot = Node()..add(_mesh(a.build(), layer: 4)));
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

  /// The fire to sit at and talk, when this phone can: at the edge of what's
  /// made, looking out.
  void sitting(bool lit) {
    if (_fire != null) _root.remove(_fire!);
    _fire = _flames = null;
    fire = null;
    if (!lit) return;
    final z = _map.todayZ - 1.6, x = _map.ownX(z) - 2.6, o = vm.Vector3(x, _map.ground(x, z), z), a = ShapeBuilder();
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
        if (t.ended) (vm.Vector3(t.x.first, _map.ground(t.x.first, t.z0) + .8, t.z0), lin(Color.lerp(t.color, const Color(0xFFFFFFFF), .5)!)),
    ];
  }

  static final _star = lin(const Color(0xFFFFF6E0)), _flame = lin(const Color(0xFFFFC46B)), _warm = lin(const Color(0xFFFFD08A)), _ember = lin(const Color(0xFFFF9A4D)), _firefly = lin(const Color(0xFFD9F27C));

  /// Behind the hills and the clouds.
  static const _sphere = 780.0;

  /// The night sky: a direction, a size and a brightness each.
  static final _night = [
    for (var i = 0; i < _stars; i++)
      () {
        final a = hash(i, 1) * 2.6 - 1.3, e = .1 + hash(i, 2) * .9;
        return (math.sin(a) * math.cos(e) * _sphere, math.sin(e) * _sphere, -math.cos(a) * math.cos(e) * _sphere, hash(i, 3) > .9 ? 1.6 : .8, .35 + .65 * hash(i, 4));
      }(),
  ];

  // Written over for every light: the glows copy what they're given.
  final _spot = vm.Vector3.zero(), _paint = vm.Vector4.zero();

  /// Every light for one frame, seen from [eye] over [z]. [up] is how high
  /// you are, 0 to 1. [fresh] is a new entry's light coming on.
  void draw(double z, vm.Vector3 eye, {double up = 0, Memory? focus, double focused = 0, String? freshId, double fresh = 1, bool moving = true}) {
    _keepPace(moving);
    if ((_eye - z).abs() > 4 || _chunks.isEmpty || _wide != up > .02) {
      _wide = up > .02;
      _eye = z;
      _ask();
    }
    if (_near != Chunk.at(z)) {
      _near = Chunk.at(z);
      _eye = z;
      for (final MapEntry(:key, :value) in _living.entries) {
        value.near(_close(key));
      }
    }
    // The hills keep their distance, and stand lower over the open valley.
    final open = _nearness(z);
    _ridge!.localTransform = vm.Matrix4.translationValues(0, 0, z - 322);
    for (final (n, z, sinks) in _ranges) {
      n.localTransform = vm.Matrix4.translationValues(0, -sinks * open, z);
    }
    for (final (n, x, y, back, pace) in _clouds) {
      n.localTransform = vm.Matrix4.translationValues((x + _air.drift * pace) % 620 - 310, y, back);
    }
    _fly(z, up);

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
    // Light catching the lake.
    if (_air.stir > 0 && up < 1 && z - _map.todayZ < 160) {
      final k = lin(Color.lerp(l.sun, const Color(0xFFFFFFFF), .5)!), bright = _air.stir * (1 - up) * (1 - .8 * _air.sky.gloom) * (1 - _air.sky.mist);
      for (var i = 0; i < 26; i++) {
        final t = _air.time * .7 + i * 1.37, turn = t.floor(), show = math.sin((t - turn) * math.pi), side = hash(i, turn) * 2 - 1, out = hash(i + 60, turn) * 2 - 1;
        put(5 + side * 26 * math.sqrt(1 - out * out), ValleyMap.lakeY + .25, _map.todayZ - 128 - out * 32, k, 1.5, bright * show * .75);
      }
    }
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
        put(eye.x + x, eye.y + y, eye.z + z, _star, size * 5, l.stars * k * (1 - up) * (1 - _air.sky.gloom));
      }
    }
    // Fireflies when it's getting dark, in the fields you walk through.
    final dark = l.lamp >= 1 ? _air.stir * (1 - up) * (1 - math.max(_air.sky.rain, _air.sky.snow)) : 0.0;
    for (var i = 0; i < 18 && dark > .01; i++) {
      final t = _air.time, side = i.isEven ? 1 : -1, zz = z + 4 - ((hash(i, 91) * 44 - z) % 44 + 44) % 44;
      final x = _map.ownX(zz) + side * (2.6 + 9 * hash(i, 92)) + math.sin(t * .5 + i * 1.7) * .9, blink = math.max(0.0, math.sin(t * (.9 + .5 * hash(i, 93)) + i * 2.4));
      put(x, _map.ground(x, zz) + .7 + .5 * hash(i, 94) + math.sin(t * .8 + i) * .3, zz + math.cos(t * .4 + i) * .7, _firefly, .62, dark * blink * blink * .9);
    }
    // Lanterns, nearest first: there's only so much room.
    final (a0, a1) = _map.between(z + 40 + 40 * up, z - 300);
    for (var i = a1 - 1; i >= a0 && n < _room - 1; i--) {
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
      if (m.big == Big.pond && _air.stir > 0 && (m.z - z).abs() < 70) {
        // Light catching the water.
        final p = landmarkOf(m);
        for (var k = 0; k < 6; k++) {
          final t = _air.time * 1.3 + k * 1.9, turn = hash(k, t.floor()) * 6.3, s = math.sin((t - t.floor()) * math.pi);
          put(p.x + math.sin(turn) * 1.4 * hash(k, 41), p.y + .25, p.z + math.cos(turn) * 1.1 * hash(k, 42), _star, .5, _air.stir * s * .8 * (1 - up));
        }
      }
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
    final bit = (ShapeBuilder()..tri(0, 0, 0)..v(0, 0, 0, vm.Vector3.zero(), 0)).build();
    return [_mesh(bit, as: _shadow), _mesh(bit, as: _pool), Node()..addComponent(InstancedMeshComponent(pines)), Node()..addComponent(InstancedMeshComponent(lanterns))];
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

  /// What grows here, how high the ground is under it, and where its middle is.
  Node? crops;
  double foot = 0, middle = 0;

  /// Where each lantern stands when it's still.
  final lampAt = <double>[];
  final crowns = <(double, double, double, Node)>[];

  /// What's drawn only close by, and what's drawn instead of it further off.
  final fine = <Node>[], rough = <Node>[];
  void near(bool on) {
    for (final n in fine) {
      n.visible = on;
    }
    for (final n in rough) {
      n.visible = !on;
    }
  }
}
