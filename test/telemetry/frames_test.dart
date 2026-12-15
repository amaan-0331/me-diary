import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:me_diary/telemetry/frames.dart';

/// A frame [at] µs on the engine's clock that took [build] and [raster] ms.
FrameTiming frame(int at, {int build = 2, int raster = 3}) {
  final b = build * 1000, r = raster * 1000;
  return FrameTiming(vsyncStart: at, buildStart: at, buildFinish: at + b, rasterStart: at + b, rasterFinish: at + b + r, rasterFinishWallTime: at + b + r);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a hitch says what was going on and whether drawing was slow', () {
    final f = Frames.instance;
    final hitches = <Hitch>[];
    f.onHitch = hitches.add;
    final start = DateTime.now();

    final replying = f.busy('ai.reply');
    f.typed();
    f.feed([for (var i = 0; i < 10; i++) frame(i * 16000), for (var i = 0; i < 5; i++) frame(200000 + i * 130000, raster: 120)]);
    f.flush();
    replying();

    expect(hitches, hasLength(1));
    final h = hitches.single;
    expect(h.doing, containsAll(['ai.reply', 'typing']));
    expect(h.frames.late, 5);
    expect(h.frames.cause, 'drawing');
    expect(h.frames.worstDrawMs, closeTo(120, 1));
    expect(h.frames.worstBuildMs, closeTo(2, 1));

    final all = f.between(start.subtract(const Duration(seconds: 5)), DateTime.now());
    expect(all.frames, 15);
    expect(all.late, 5);
    expect(all.keys, 1);
  });

  test('one slightly late frame is not a hitch', () {
    final f = Frames.instance;
    final hitches = <Hitch>[];
    f.onHitch = hitches.add;
    f.feed([frame(0), frame(16000, build: 25), frame(48000)]);
    f.flush();
    expect(hitches, isEmpty);
  });
}
