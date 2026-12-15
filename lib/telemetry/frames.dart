import 'dart:async';
import 'dart:math';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

/// Every frame of the last minute or so, and what the app was doing
/// meanwhile (an AI reply, a model loading, you typing), so a hitch can be
/// put beside its cause: was it building the screen (Dart) or drawing it
/// (the graphics chip, which the AI may be busy with too)?
///
/// Only times and counts: never what was typed.
class Frames {
  Frames._();

  static final instance = Frames._();

  /// About a minute at 120 Hz.
  static const _cap = 8192;

  final _at = Int64List(_cap); // When the frame finished drawing, µs since epoch.
  final _build = Int32List(_cap); // µs
  final _raster = Int32List(_cap); // µs
  var _n = 0; // Frames seen in all; the newest is at (_n - 1) % _cap.

  /// When you pressed keys lately, µs since epoch.
  final _keys = <int>[];

  /// What's going on now, by name (more than one of a kind can be open), and
  /// what was going on lately, as (what, from, to) in µs since epoch.
  final _open = <String, List<int>>{};
  final _done = <(String, int, int)>[];

  /// A run of late frames: when it began, and its last late frame ended.
  int? _hitchFrom, _hitchTo;
  Timer? _hitchEnds;

  /// Hears each hitch once it's over.
  void Function(Hitch h)? onHitch;

  var _watching = false;

  void start() {
    if (_watching) return;
    _watching = true;
    SchedulerBinding.instance.addTimingsCallback(feed);
  }

  static int get _now => DateTime.now().microsecondsSinceEpoch;

  /// The screen's refresh, in µs.
  static int get budget {
    final rate = PlatformDispatcher.instance.views.firstOrNull?.display.refreshRate ?? 60;
    return (1e6 / (rate <= 0 ? 60 : rate)).round();
  }

  /// Something has begun; call what this returns when it's over.
  void Function() busy(String what) {
    final from = _now;
    (_open[what] ??= []).add(from);
    var over = false;
    return () {
      if (over) return;
      over = true;
      _open[what]?.remove(from);
      if (_open[what]?.isEmpty ?? false) _open.remove(what);
      _done.add((what, from, _now));
      _forget();
    };
  }

  /// Something brief, like a screen opening.
  void pulse(String what, Duration d) {
    final from = _now;
    _done.add((what, from, from + d.inMicroseconds));
    _forget();
  }

  /// A key pressed (in the chat, the diary): just when, never which.
  void typed() {
    _keys.add(_now);
    if (_keys.length > 512) _keys.removeRange(0, 256);
  }

  void _forget() {
    final old = _now - 120 * 1000000;
    _done.removeWhere((d) => d.$3 < old);
  }

  /// What was going on at any time from [from] to [to] (µs): "typing" when a
  /// key was pressed within a second of it.
  Set<String> doingBetween(int from, int to) => {
    for (final MapEntry(:key, :value) in _open.entries)
      if (value.any((s) => s <= to)) key,
    for (final (what, s, e) in _done)
      if (s <= to && e >= from) what,
    if (_keys.any((k) => k <= to && k >= from - 1000000)) 'typing',
  };

  /// A batch of frames from the engine.
  @visibleForTesting
  void feed(List<FrameTiming> timings) {
    if (timings.isEmpty) return;
    // Frame times are on the engine's own clock; the batch comes as the last
    // of them finishes drawing, so line that one up with now.
    final last = timings.map((t) => t.timestampInMicroseconds(FramePhase.rasterFinish)).reduce(max);
    final shift = _now - last;
    final b = budget;
    for (final t in timings) {
      final at = t.timestampInMicroseconds(FramePhase.rasterFinish) + shift;
      final build = t.buildDuration.inMicroseconds, raster = t.rasterDuration.inMicroseconds;
      final i = _n % _cap;
      _at[i] = at;
      _build[i] = min(build, 0x7fffffff);
      _raster[i] = min(raster, 0x7fffffff);
      _n++;
      _hitch(at - max(build, raster), at, max(build, raster) > b);
    }
  }

  /// Late frames close together are one hitch; it's over after 400 ms of
  /// frames on time (or none at all).
  void _hitch(int start, int end, bool late) {
    if (_hitchFrom == null) {
      if (!late) return;
      _hitchFrom = start;
    }
    if (late) _hitchTo = end;
    if (end - _hitchTo! > 400000) {
      _endHitch();
    } else {
      _hitchEnds?.cancel();
      _hitchEnds = Timer(const Duration(milliseconds: 1500), _endHitch);
    }
  }

  /// Ends a hitch now, as 1.5 s without frames would.
  @visibleForTesting
  void flush() => _endHitch();

  void _endHitch() {
    _hitchEnds?.cancel();
    final from = _hitchFrom, to = _hitchTo;
    _hitchFrom = _hitchTo = null;
    if (from == null || to == null) return;
    final s = between(DateTime.fromMicrosecondsSinceEpoch(from), DateTime.fromMicrosecondsSinceEpoch(to));
    // One frame a bit late isn't something you'd notice: four refreshes
    // missed in one go, or a dozen late frames, is.
    if (s.worstMs < 4 * budget / 1000 && s.late < 12) return;
    onHitch?.call(Hitch(from: s.from, to: s.to, frames: s, doing: doingBetween(from, to)));
  }

  /// The frames drawn from [from] to [to].
  FrameStats between(DateTime from, DateTime to) {
    final a = from.microsecondsSinceEpoch, z = to.microsecondsSinceEpoch;
    final b = budget;
    var frames = 0, late = 0, frozen = 0, byBuild = 0, byRaster = 0, worst = 0, worstBuild = 0, worstRaster = 0;
    for (var k = _n - 1; k >= 0 && k >= _n - _cap; k--) {
      final i = k % _cap;
      final at = _at[i];
      if (at < a) break;
      if (at > z) continue;
      final build = _build[i], raster = _raster[i], took = max(build, raster);
      frames++;
      worst = max(worst, took);
      worstBuild = max(worstBuild, build);
      worstRaster = max(worstRaster, raster);
      if (took > 700000) frozen++;
      if (took > b) {
        late++;
        if (build > b) byBuild++;
        if (raster > b) byRaster++;
      }
    }
    final keys = _keys.where((k) => k >= a && k <= z).length;
    return FrameStats(
      from: from,
      to: to,
      frames: frames,
      late: late,
      frozen: frozen,
      lateBuilding: byBuild,
      lateDrawing: byRaster,
      worstMs: worst / 1000,
      worstBuildMs: worstBuild / 1000,
      worstDrawMs: worstRaster / 1000,
      keys: keys,
    );
  }
}

class FrameStats {
  const FrameStats({
    required this.from,
    required this.to,
    required this.frames,
    required this.late,
    required this.frozen,
    required this.lateBuilding,
    required this.lateDrawing,
    required this.worstMs,
    required this.worstBuildMs,
    required this.worstDrawMs,
    required this.keys,
  });

  final DateTime from, to;
  final int frames, late, frozen;

  /// Late frames where building the screen overran, and where drawing it
  /// did (both can).
  final int lateBuilding, lateDrawing;
  final double worstMs, worstBuildMs, worstDrawMs;

  /// Keys pressed meanwhile.
  final int keys;

  /// What made it late: "building" (the app's Dart code), "drawing" (the
  /// graphics chip), "both", or "none".
  String get cause => late == 0
      ? 'none'
      : lateBuilding > 0 && lateDrawing > 0
      ? 'both'
      : lateBuilding > 0
      ? 'building'
      : 'drawing';

  /// The numbers, for a report.
  Map<String, num> get counts => {
    'frames': frames,
    'frames.late': late,
    'frames.frozen': frozen,
    'frames.late_building': lateBuilding,
    'frames.late_drawing': lateDrawing,
    'keys': keys,
  };
  Map<String, num> get ms => {'frame.worst': worstMs, 'frame.worst_building': worstBuildMs, 'frame.worst_drawing': worstDrawMs};
}

class Hitch {
  const Hitch({required this.from, required this.to, required this.frames, required this.doing});

  final DateTime from, to;
  final FrameStats frames;
  final Set<String> doing;
}
