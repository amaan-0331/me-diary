import 'package:flutter_test/flutter_test.dart';
import 'package:me_diary/diary/model.dart';
import 'package:me_diary/diary/store.dart';
import 'package:me_diary/diary/valley/air.dart';
import 'package:me_diary/diary/valley/chunk.dart';
import 'package:me_diary/diary/valley/land.dart';

void main() {
  /// Seconds until there's nothing left to draw.
  double settles(Air air, Sky to) {
    for (var i = 1; i <= 40 * 30; i++) {
      air.advance(1 / 30, to);
      if (air.resting(to)) return i / 30;
    }
    return double.infinity;
  }

  test('the air stirs, and settles by itself; rain is given longer', () {
    final air = Air(), rain = Sky.of('rain');
    expect(air.resting(Sky.clear), isTrue);
    air.wake();
    expect(settles(air, Sky.clear), inInclusiveRange(8, 13));
    air.wake();
    expect(settles(air, rain), inInclusiveRange(13, 19));
    // The rain has stopped, but it's still that day.
    expect(air.stir, 0);
    expect(air.sky.gloom, rain.gloom);
    expect(air.lean(3, -20), 0);
  });

  test('moving on keeps it going, and no two frames jump', () {
    final air = Air()..wake(), storm = Sky.of('storm');
    var was = 0.0, dark = 0.0;
    for (var i = 0; i < 900; i++) {
      if (i % 60 == 0) air.wake();
      air.advance(1 / 30, i < 450 ? storm : Sky.clear);
      expect((air.stir - was).abs(), lessThan(.06));
      expect((air.sky.gloom - dark).abs(), lessThan(.06));
      was = air.stir;
      dark = air.sky.gloom;
    }
    expect(air.stir, 1);
  });

  test('birds take their time coming, are gone before all is still, and stay away in the rain', () {
    final air = Air()..wake();
    for (var i = 0; i < 60; i++) {
      air.advance(1 / 30, Sky.clear);
    }
    expect(air.stir, 1);
    expect(air.birds, inExclusiveRange(.1, .5));
    settles(air, Sky.clear);
    expect(air.birds, 0);
    // The clouds stop where they are.
    final at = air.drift;
    expect(at, greaterThan(1));
    air.advance(1, Sky.clear);
    expect(air.drift, at);
    air.wake();
    for (var i = 0; i < 200; i++) {
      air.advance(1 / 30, Sky.of('storm'));
    }
    expect(air.birds, lessThan(.01));
  });

  test('for someone who wants no motion, only the light changes', () {
    final air = Air()
      ..wake()
      ..advance(.1, Sky.clear)
      ..still(Sky.of('storm'));
    expect(air.stir, 0);
    expect(air.lean(1, 1), 0);
    expect(air.sky.gloom, 1);
    expect(air.resting(Sky.of('storm')), isTrue);
  });

  test('every kind of weather the diary keeps has a sky; none, or an unknown one, is clear', () {
    for (final c in ['partly', 'cloudy', 'rain', 'storm', 'snow', 'fog']) {
      expect(EntryWeather.conditionName(c), isNot(c));
      expect(Sky.of(c).from(Sky.clear), greaterThan(.05), reason: c);
    }
    for (final c in [null, 'clear', 'hail']) {
      expect(identical(Sky.of(c), Sky.clear), isTrue);
    }
  });

  test('a memory has the weather kept with it and nothing made up, and a big day’s tree stands by itself', () {
    final store = DiaryStore.memory();
    Entry e(String id, int year, {EntryWeather? weather, Big? big}) => Entry(id: id, date: FuzzyDate.day(year, 1, 5), written: DateTime(2026), text: id, weather: weather, big: big);
    store
      ..putEntry(e('wet', 2024, weather: const EntryWeather(tempC: 9, condition: 'rain')))
      ..putEntry(e('winter', 2020, big: Big.tree));
    final map = ValleyMap.of(store), shaper = Shaper(map, const Look(Hour.day));
    expect({for (final m in map.memories) m.id: m.weather}, {'wet': 'rain', 'winter': null});
    final crowns = [for (var i = Chunk.at(map.endZ) - 1; i < Chunk.at(map.todayZ) + 2; i++) ...shaper.build(i).crowns];
    expect(crowns, hasLength(1));
    final (x, y, z, shape) = crowns.single;
    final tree = map.memories.last;
    expect((x, z), map.landmark(tree));
    expect(y, map.ground(x, z));
    // Around its own foot, so that leaning leaves the foot where it is.
    expect(shape.low.$2, closeTo(0, .01));
  });
}
