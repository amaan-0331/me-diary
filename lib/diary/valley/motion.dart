import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';

/// A life told in at most [most] memories, for when it can't be flown
/// through: the first one, the [big] days, enough of the rest to leave no long
/// gaps, and today (0) last. [count] is how many places there are to stand.
List<int> lifeInSteps(int count, Iterable<int> big, {int most = 14}) {
  if (count < 2) return const [0];
  final days = [...big]..sort(), keep = {0, count - 1};
  final room = most - keep.length;
  for (var i = 0; i < math.min(room, days.length); i++) {
    keep.add(days[days.length <= room ? i : (i * (days.length - 1) / (room - 1)).round()]);
  }
  while (keep.length < math.min(most, count)) {
    // The middle of the longest gap.
    final at = [...keep]..sort();
    var a = 0;
    for (var i = 1; i < at.length - 1; i++) {
      if (at[i + 1] - at[i] > at[a + 1] - at[a]) a = i;
    }
    keep.add((at[a] + at[a + 1]) ~/ 2);
  }
  return [...keep]..sort((a, b) => b.compareTo(a));
}

/// Where you are among your memories (0 is today, 3 is the third one back),
/// and everything that moves you: a finger, a flick, the two buttons. Later is
/// ahead of you, so pulling the land down towards you brings what came next,
/// the same way as on the Life page.
///
/// They all push the same target, and the eye follows it on a soft spring, so
/// nothing ever starts or stops with a jerk whatever is doing the pushing.
class Motion {
  Motion(TickerProvider vsync, this.onMove, {required this.onStep}) {
    _ticker = vsync.createTicker((now) {
      // In small even steps, so a late frame never makes you walk slower.
      final dt = math.min(.4, (now - _then).inMicroseconds / 1e6), n = (dt * 60).ceil();
      _then = now;
      for (var i = 0; i < n; i++) {
        _advance(dt / n);
      }
      if (n > 0) onMove();
    });
  }

  final void Function() onMove, onStep;
  late final Ticker _ticker;
  Duration _then = Duration.zero;
  int count = 2;
  double u = 0, _to = 0, _v = 0;

  /// 1 when you're looking at one memory, 0 when the years are rushing by.
  double calm = 1;

  double _coast = 0, _hold = 0, _held = 0, _soft = .14, _finger = 0;
  bool _down = false;
  Duration? _last;

  /// Told once, when you've come to rest where you were sent.
  void Function()? _arrived;

  double get _end => count - 1.0;

  /// How much further a fast finger goes: enough that a few strokes cross
  /// your whole life, however many memories are in it.
  double get _most => (count * .055).clamp(2.0, 34.0);

  static double _ease(double k) {
    k = k.clamp(0.0, 1.0);
    return k * k * (3 - 2 * k);
  }

  double get _gain => 1 + (_most - 1) * _ease((_finger - 520) / 1900);

  void _wake() {
    if (_ticker.isActive) return;
    _then = Duration.zero;
    _ticker.start();
  }

  void grab() {
    _down = true;
    _arrived = null;
    _coast = 0;
    _to = u;
    _finger = 0;
    _last = null;
    _soft = .085;
  }

  /// About a thumb's width of slow dragging is one memory.
  static const _width = 104.0;
  void drag(double dy, Duration? now) {
    if (now != null && _last != null) {
      final ms = math.max(1.0, (now - _last!).inMicroseconds / 1000);
      _finger += (dy.abs() / ms * 1000 - _finger) * (1 - math.exp(-ms / 90));
    }
    _last = now;
    _to = (_to - dy / _width * _gain).clamp(0.0, _end);
    _wake();
  }

  void release(double speed) {
    _down = false;
    _soft = .17;
    _finger = math.max(_finger, speed.abs() * .7);
    if (speed.abs() < 650) {
      // A small, deliberate nudge is enough to go on to the next one.
      final d = _to - _to.roundToDouble();
      _to = (d.abs() > .22 ? (d > 0 ? _to.ceilToDouble() : _to.floorToDouble()) : _to.roundToDouble()).clamp(0, _end);
      if (d.abs() > .22 && (_to - u).abs() < .22) _to = _to.roundToDouble();
    } else {
      _coast = -speed / _width * _gain * .42;
    }
    _wake();
  }

  void step(int by) {
    _coast = 0;
    _soft = .2;
    _to = (_to.roundToDouble() + by).clamp(0, _end);
    _wake();
  }

  /// Held down, a button walks, then runs. 0 lets go.
  void hold(double way) {
    _hold = way;
    _held = 0;
    _coast = 0;
    _soft = way == 0 ? .22 : .16;
    if (way == 0) _to = (_to + _v * .12).roundToDouble().clamp(0, _end);
    _wake();
  }

  void goTo(double to, {bool slow = false, void Function()? then}) {
    _coast = 0;
    _hold = 0;
    _soft = slow ? .2 : (.2 + math.min(.3, (to - u).abs() * .01));
    _to = to.clamp(0, _end);
    _arrived = then;
    _wake();
  }

  void jump(double to) {
    u = _to = to.clamp(0, _end);
    _v = _coast = _hold = 0;
    calm = 1;
  }

  void tick(double dt) {
    _advance(dt);
    onMove();
  }

  void _advance(double dt) {
    final was = u.round();
    if (_hold != 0) {
      _held += dt;
      _to = (_to + _hold * (2.4 + (_most * 5) * _ease(_held / 4.5)) * dt).clamp(0.0, _end);
    } else if (_coast != 0) {
      _to = (_to + _coast * dt).clamp(0.0, _end);
      _coast *= math.exp(-dt / .38);
      if (_coast.abs() < 3) {
        // Always put you down at a memory.
        _to = (_to + _coast * .2).roundToDouble().clamp(0, _end);
        _coast = 0;
      }
    }
    // A critically damped spring: eases in, eases out, never overshoots.
    final w = 2 / _soft, x = w * dt, e = 1 / (1 + x + .48 * x * x + .235 * x * x * x), d = u - _to, k = (_v + w * d) * dt;
    _v = (_v - w * k) * e;
    u = (_to + (d + k) * e).clamp(0.0, _end);
    final want = 1 - _ease((_v.abs() - 3.5) / 7);
    calm += (want - calm) * (1 - math.exp(-dt / (want < calm ? .22 : .3)));
    if (u.round() != was && calm > .6) onStep();
    final still = !_down && _hold == 0 && _coast == 0 && (u - _to).abs() < .002 && _v.abs() < .01 && calm > .995;
    if (still) {
      u = _to;
      _v = 0;
      calm = 1;
      if (_ticker.isActive) _ticker.stop();
      final then = _arrived;
      _arrived = null;
      if (then != null) scheduleMicrotask(then);
    } else if (_down && (u - _to).abs() < .0005 && _v.abs() < .002 && calm > .995 && _ticker.isActive) {
      _ticker.stop();
    }
  }

  /// Somewhere new, keeping still: the diary changed around you.
  void settle(int stops, double at) {
    final moving = _ticker.isActive;
    count = stops;
    if (!moving) return jump(at);
    final by = at - u;
    u = at.clamp(0, _end);
    _to = (_to + by).clamp(0, _end);
  }

  void dispose() => _ticker.dispose();
}
