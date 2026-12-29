import 'dart:math' as math;

import 'package:flutter/animation.dart';
import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import 'land.dart';
import 'motion.dart';
import 'world.dart';

/// Where things are on the screen, for one frame's camera.
class Lens {
  Lens(this.camera, this.size) : _to = camera.getViewTransform(size.toSize2D()).storage;

  final PerspectiveCamera camera;
  final Size size;
  final List<double> _to;

  Offset? at(double x, double y, double z) {
    final m = _to, w = m[3] * x + m[7] * y + m[11] * z + m[15];
    if (w <= 0) return null;
    return Offset(((m[0] * x + m[4] * y + m[8] * z + m[12]) / w + 1) / 2 * size.width, (1 - (m[1] * x + m[5] * y + m[9] * z + m[13]) / w) / 2 * size.height);
  }

  Offset? of(vm.Vector3 p) => at(p.x, p.y, p.z);
}

double ease(double k) => k * k * (3 - 2 * k);

/// Where you look from. You walk your own path and look along it; nothing
/// pulls you sideways.
class Eye {
  Eye(this.world, this.motion);

  final ValleyWorld world;
  final Motion motion;

  /// 0 to 1 each: risen above the valley, gone up to an entry, bent over a
  /// plot to write, and stood back from something tall on it.
  double up = 0, near = 0, desk = 0, tall = 0;

  /// 0 to 1: the lower half of the screen is covered, so look further down.
  double low = 0;

  /// The entry [near] goes to, and the plot [desk] is over.
  Memory? at;
  vm.Vector3? plot;

  /// How nearly you stand at a big day, 0 to 1.
  double get _big {
    final all = world.stops, i = motion.u.floor().clamp(0, all.length - 1), k = motion.u - i;
    double at(int i) => i < all.length && all[i].memory?.big != null ? 1 : 0;
    return (at(i) * (1 - ease(k)) + at(i + 1) * ease(k)) * motion.calm;
  }

  PerspectiveCamera get camera {
    final map = world.map, zu = world.zAt(motion.u), z0 = zu + 7.2, k = ease(up);
    double own(double on) => map.ownX(zu - on);
    final x = own(0) * .85, ahead = own(16) * .5 + own(5) * .5, lift = (1 - motion.calm) * 1.9;
    final gp = vm.Vector3(x, map.ground(x, z0 + 9) + 4.6 + lift, z0 + 9.5), gt = vm.Vector3(x + (ahead - x) * .5, map.ground(x, z0 - 20) + 1.2, z0 - 24);
    // At today you stand a little higher, to see out over what's still open.
    final edge = ease((1 - motion.u).clamp(0.0, 1.0)) * (1 - k);
    gp
      ..y += 3.6 * edge
      ..z += 7 * edge;
    gt.y += .6 * edge;
    // A day that mattered opens out in front of you: a step back and up.
    final big = _big * (1 - k);
    gp
      ..y += .7 * big
      ..z += 2.2 * big;
    gt.y += 1.5 * big;
    // From above, where you are is a little over the middle, as on the Life
    // page: what came before lies below it.
    final o = -7.0 - 16 * low;
    final ap = vm.Vector3(1, 104, z0 + 12 - o), at0 = vm.Vector3(1, 0, z0 - 8 - o), hk = math.pow(k, 1.6).toDouble();
    var p = vm.Vector3(gp.x + (ap.x - gp.x) * k, gp.y + (ap.y - gp.y) * hk, gp.z + (ap.z - gp.z) * k), g = gt + (at0 - gt) * k;
    void lean(double by, vm.Vector3 pos, vm.Vector3 to) {
      p = p + (pos - p) * by;
      g = g + (to - g) * by;
    }

    if (at case final m? when near > 0) {
      final l = world.lanternOf(m), s = l.x < x ? 1 : -1;
      lean(
        Curves.easeInOutCubic.transform(near),
        vm.Vector3(l.x + s * 1.4, math.max(l.y + 1.1, map.ground(l.x + s, l.z + 6.5) + 1.4), l.z + 6.5),
        vm.Vector3(l.x + s * .3, l.y - 1.6, l.z - 1),
      );
    }
    if (desk > 0) {
      final q = plot ?? world.plot, own = map.ownX(q.z), dx = q.x - own, b = Curves.easeInOutCubic.transform(tall);
      // The plot sits in the strip above the words; something tall on it
      // needs a few steps back to be seen whole.
      final pos = vm.Vector3(own + dx * .8, q.y + 4.3, q.z + 8.6), to = vm.Vector3(q.x, q.y - 4.7, q.z);
      lean(
        Curves.easeInOutCubic.transform(desk),
        pos + (vm.Vector3(own + dx * .55, q.y + 5, q.z + 17) - pos) * b,
        to + (vm.Vector3(own + dx * .9, q.y - .6, q.z - 2) - to) * b,
      );
    }
    return PerspectiveCamera(position: p, target: g, up: vm.Vector3(0, 1, 0), fovRadiansY: 50 * math.pi / 180, fovNear: .3, fovFar: 900);
  }
}
