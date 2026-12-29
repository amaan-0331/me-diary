import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Color, HSVColor;
import 'package:me_diary/diary/model.dart';
import 'package:me_diary/diary/store.dart';
import 'package:me_diary/diary/valley/chunk.dart';
import 'package:me_diary/diary/valley/land.dart';
import 'package:me_diary/diary/valley/motion.dart';

import 'sample.dart';

void main() {
  test('every entry has its own place, in order, on the side of who was there', () async {
    final store = await sampleStore(), map = ValleyMap.of(store);
    expect(map.memories.map((m) => m.id), store.entries.map((e) => e.id));
    for (var i = 1; i < map.memories.length; i++) {
      expect(map.memories[i].z - map.memories[i - 1].z, greaterThan(1.7), reason: 'memory $i');
    }
    // What came later is ahead, and today furthest of all.
    expect(map.memories.first.z, greaterThan(map.todayZ));
    expect(map.endZ, greaterThan(map.memories.last.z));
    for (final m in map.memories.where((m) => m.people.isNotEmpty)) {
      final path = map.trailOf[m.people.first]!.at(m.z), own = map.ownX(m.z);
      if ((path - own).abs() > 3.2) expect((m.x - own).sign, (path - own).sign, reason: m.id);
    }
  });

  test('a new entry never moves the ground under the others', () async {
    final store = await sampleStore();
    for (var i = 0; i < 40; i++) {
      store.putEntry(Entry(id: 'x$i', date: FuzzyDate.day(2010 + i ~/ 4, 1 + i % 12, 3), written: DateTime(2026), text: 'x'));
    }
    final before = ValleyMap.of(store);
    store.putEntry(Entry(id: 'new', date: FuzzyDate.of(DateTime.now()), minute: 1439, written: DateTime.now(), text: 'Now'));
    final after = ValleyMap.of(store, before: before);
    final was = {for (final m in before.memories) m.id: m.z};
    expect(after.memories.first.id, 'new');
    for (final m in after.memories.skip(1)) {
      expect(m.z, closeTo(was[m.id]!, 1e-6));
    }
    expect(after.todayZ, lessThan(before.todayZ));
  });

  test('an empty diary, two entries at the same moment, and only yourself', () {
    final store = DiaryStore.memory();
    final empty = ValleyMap.of(store);
    expect(empty.memories, isEmpty);
    expect(empty.endZ - empty.todayZ, greaterThan(100));
    expect(Shaper(empty, const Look(Hour.day)).build(0).fields.isEmpty, isTrue);
    for (final id in ['a', 'b', 'c']) {
      store.putEntry(Entry(id: id, date: const FuzzyDate.year(2007), written: DateTime(2026), text: id));
    }
    final map = ValleyMap.of(store);
    expect({for (final m in map.memories) m.z}.length, 3);
    for (var i = Chunk.at(map.endZ) - 1; i < Chunk.at(map.todayZ) + 4; i++) {
      final c = Shaper(map, const Look(Hour.dusk)).build(i);
      expect(c.land.p.every((v) => v.isFinite), isTrue);
      expect(c.paths.p.every((v) => v.isFinite), isTrue);
    }
  });

  test('a diary of thousands is laid out and shaped quickly', () async {
    final store = await sampleStore(), r = Random(2), ids = [for (final p in store.people) if (!p.isYou) p.id];
    final entries = [
      for (var i = 0; i < 5000; i++)
        Entry(
          id: 'm$i',
          date: FuzzyDate.day(2004 + r.nextInt(22), 1 + r.nextInt(12), 1 + r.nextInt(28)),
          written: DateTime(2026),
          text: 'x',
          people: r.nextInt(4) == 0 ? [] : [ids[r.nextInt(ids.length)]],
          feeling: r.nextInt(3) == 0 ? null : Feeling(r.nextDouble() * 2 - 1, r.nextDouble() * 2 - 1),
          big: r.nextInt(150) == 0 ? Big.values[r.nextInt(5)] : null,
        ),
    ];
    await store.replaceWith({...store.toJson(), 'entries': [for (final e in entries) e.toJson()]});
    final w = Stopwatch()..start(), map = ValleyMap.of(store), laid = w.elapsedMilliseconds;
    w.reset();
    final s = Shaper(map, const Look(Hour.dusk)), ready = w.elapsedMilliseconds;
    w.reset();
    var verts = 0, far = 0;
    for (var i = -60; i < -40; i++) {
      final c = s.build(i);
      verts += [c.land, c.fallow, c.fields, c.paths, c.edges, c.stands, c.crops, c.casts, c.pools].fold(0, (n, s) => n + s.p.length) ~/ 3;
      far += [c.land, c.plain, c.fields, c.paths, c.stands].fold(0, (n, s) => n + s.i.length) ~/ 3;
    }
    final each = w.elapsedMilliseconds / 20;
    printOnFailure('land $laid ms, sowing $ready ms, a chunk $each ms, ${verts ~/ 20} points, ${(map.endZ - map.todayZ).round()} long');
    // ignore: avoid_print
    print('land $laid ms, sowing $ready ms, a chunk $each ms, ${verts ~/ 20} points, ${(map.endZ - map.todayZ).round()} long');
    expect(map.memories.length, 5000);
    expect(each, lessThan(400));
    // What a phone has to draw for one stretch, however full it is.
    expect(verts ~/ 20, lessThan(45000));
    // Most of what's in view is far off, and far simpler (triangles).
    expect(far ~/ 20, lessThan(16000));
  });

  test('every feeling grows something of its own, and nothing grows on a path', () async {
    expect(Crop.of(null), isNull);
    expect({for (final f in const [Feeling(.5, .5), Feeling(.5, -.5), Feeling(-.5, -.5), Feeling(-.5, .5)]) Crop.of(f)}, Crop.values.toSet());
    final store = await sampleStore(), map = ValleyMap.of(store), s = Shaper(map, const Look(Hour.day));
    var plants = 0;
    for (var i = Chunk.at(map.endZ) - 1; i < Chunk.at(map.todayZ) + 1; i++) {
      final p = s.build(i).crops.p;
      // The feet of each leaf are its first two points.
      for (var v = 0; v + 8 < p.length; v += 9) {
        plants++;
        for (final t in map.trails) {
          if (p[v + 2] < t.z0 || p[v + 2] > t.z1) continue;
          expect((t.at(p[v + 2]) - p[v]).abs(), greaterThan(t.wide[((p[v + 2] - t.z0) / Trail.step).round().clamp(0, t.x.length - 1)] * .5), reason: 'on ${t.id}');
        }
      }
    }
    expect(plants, greaterThan(100));
  });

  test('shadows are long when the sun is low, fall away from it, and are never black', () async {
    double long(Hour h) {
      final (x, z) = lights[h]!.shadow;
      return sqrt(x * x + z * z);
    }

    expect(long(Hour.dusk), greaterThan(long(Hour.night)));
    expect(long(Hour.night), greaterThan(long(Hour.day)));
    final map = ValleyMap.of(await sampleStore());
    for (final h in Hour.values) {
      final l = lights[h]!;
      final (x, z) = l.shadow;
      expect(x * l.dir.$1 + z * l.dir.$3, isNegative, reason: h.name);
      expect(l.cast.a, lessThan(.65), reason: h.name);
      final c = Shaper(map, Look(h)).build(-1);
      expect(c.casts.isEmpty, isFalse, reason: h.name);
      expect(c.casts.p.every((v) => v.isFinite), isTrue, reason: h.name);
      // By day the lanterns light nothing.
      expect(c.pools.isEmpty, h == Hour.day, reason: h.name);
    }
  });

  test('past today the paths stop, and a wild valley opens: nobody has planted anything there', () async {
    final store = await sampleStore(), map = ValleyMap.of(store), s = Shaper(map, const Look(Hour.day));
    // Beyond the first stretch: no fields, paths, shadows or lanterns.
    for (final out in [60.0, 130.0]) {
      final c = s.build(Chunk.at(map.todayZ - out));
      for (final shape in [c.fallow, c.plain, c.fields, c.paths, c.pools]) {
        expect(shape.isEmpty, isTrue);
      }
      expect(c.lanterns, isEmpty);
      expect(c.land.isEmpty, isFalse);
    }
    // Flowers ahead, but none among what you've lived.
    expect(s.build(Chunk.at(map.todayZ - 40)).crops.isEmpty, isFalse);
    // The land falls away below today, down to the lake.
    expect(map.ground(5, map.todayZ - 128), lessThan(ValleyMap.lakeY));
    expect(map.shore(5, map.todayZ - 128), lessThan(.1));
    // Everyone still here comes a few steps past today; nobody else does.
    for (final p in store.people) {
      final t = map.trailOf[p.id]!;
      expect(t.z0 < map.todayZ - 5, p.name != 'Sam' && !t.ended, reason: p.name);
      expect(t.z0, greaterThan(map.todayZ - 25), reason: p.name);
    }
  });

  test('a life in steps: from the first memory to today, big days in, no long gaps', () {
    expect(lifeInSteps(1, const []), [0]);
    expect(lifeInSteps(2, const []), [1, 0]);
    expect(lifeInSteps(6, const [3]), [5, 4, 3, 2, 1, 0], reason: 'a short life in full');
    final long = lifeInSteps(2500, const [3, 700, 2000]);
    expect(long, hasLength(14));
    expect((long.first, long.last), (2499, 0));
    expect(long, containsAll([3, 700, 2000]));
    for (var i = 1; i < long.length; i++) {
      expect(long[i - 1] - long[i], inInclusiveRange(1, 400));
    }
    final busy = lifeInSteps(300, [for (var i = 0; i < 300; i += 2) i]);
    expect(busy.length, lessThanOrEqualTo(14));
    expect((busy.first, busy.last), (299, 0));
  });

  test('a sunset keeps the colours of feelings', () {
    double hue(Hour h, double x, double y) {
      final l = lights[h]!, c = Shade(l).of(lin(fieldColor(Feeling(x, y))), 0, 1, 0, 1, l.holds), most = [c.x, c.y, c.z].reduce((a, b) => a > b ? a : b);
      return HSVColor.fromColor(Color.from(alpha: 1, red: c.x / most, green: c.y / most, blue: c.z / most)).hue;
    }

    for (final (x, y) in const [(.9, .8), (.8, -.7), (-.8, -.7), (-.8, .8)]) {
      final off = (hue(Hour.dusk, x, y) - hue(Hour.day, x, y)).abs();
      expect(off > 180 ? 360 - off : off, lessThan(15), reason: '$x, $y');
    }
  });

  test('big days are kept with the entry', () {
    final e = Entry(id: 'a', date: const FuzzyDate.year(2020), written: DateTime(2020), text: 'She said yes! And then it rained.', big: Big.arch);
    expect(Entry.fromJson(e.toJson()).big, Big.arch);
    expect(e.short, 'She said yes');
    expect(Entry.fromJson({...e.toJson(), 'big': 'castle'}).big, isNull);
  });

  test('a day sits at its noon, and its minutes keep their order, leap years and all', () {
    expect(const FuzzyDate.day(2024, 1, 1).t, closeTo(2024 + .5 / 366, 1e-9));
    expect(const FuzzyDate.day(2025, 12, 31).t, closeTo(2025 + 364.5 / 365, 1e-9));
    const d = FuzzyDate.day(2025, 3, 30);
    expect([d.at(0), d.at(90), d.t, d.at(1439), const FuzzyDate.day(2025, 3, 31).at(0)], orderedEquals([...{d.at(0), d.at(90), d.t, d.at(1439), const FuzzyDate.day(2025, 3, 31).at(0)}]..sort()));
  });
}
