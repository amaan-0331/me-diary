import 'package:flutter_test/flutter_test.dart';
import 'package:me_diary/diary/lines/engine.dart';
import 'package:me_diary/diary/lines/layout.dart';
import 'package:me_diary/diary/lines/room.dart';
import 'package:me_diary/diary/model.dart';
import 'package:me_diary/diary/store.dart';

/// How Life is spaced: a stretch for every memory, and short empty years.
void main() {
  final now = DateTime(2026, 12, 29, 12);

  (DiaryStore, Person) family() {
    final store = DiaryStore.memory();
    store.putPerson(store.you..since = FuzzyDate.year(1990));
    return (store, store.addPerson('Mum', group: PersonGroup.family, since: FuzzyDate.year(1960)));
  }

  void write(DiaryStore s, Person p, String id, FuzzyDate d) => s.putEntry(Entry(id: id, date: d, written: now, text: id, people: [p.id]));

  test('every memory has room, however close in time', () {
    final (s, mum) = family();
    for (var d = 1; d <= 28; d++) {
      write(s, mum, 'd$d', FuzzyDate.of(DateTime(2026, 11, d)));
    }
    write(s, mum, 'same', FuzzyDate.of(DateTime(2026, 11, 28)));
    write(s, mum, 'old', FuzzyDate.year(1999));
    final room = LinesRoom.roomy(buildLines(s, now: now));
    expect(room.count, 30);
    for (var i = 1; i < room.memories.length; i++) {
      expect(room.memories[i] - room.memories[i - 1], greaterThanOrEqualTo(LinesRoom.memory));
    }
    // 27 quiet years take less than a month of writing every day.
    expect(room.memories[1] - room.memories[0], lessThan(room.memories.last - room.memories[1]));
  });

  test('places and times agree, and time only goes one way', () {
    final (s, mum) = family();
    for (final y in [1970, 1999, 2010, 2011, 2025]) {
      write(s, mum, 'y$y', FuzzyDate.year(y));
    }
    final d = buildLines(s, now: now), room = LinesRoom.roomy(d);
    expect(room.timeAt(0), d.nowT);
    expect(room.timeAt(room.start), d.minT);
    for (final (i, m) in d.memories.indexed) {
      expect(room.memories[i], greaterThan(room.start), reason: 'even from before the timeline starts');
      if (m.at < d.minT) continue;
      expect(room.timeAt(room.memories[i]), m.at);
      expect(room.at(m.at), closeTo(room.memories[i], 1e-6));
    }
    var last = double.negativeInfinity, soft = double.negativeInfinity;
    for (var p = room.start; p <= 0; p += 3) {
      expect(room.timeAt(p), greaterThanOrEqualTo(last));
      expect(room.soft(p), greaterThanOrEqualTo(soft));
      expect(room.soft(p), closeTo(room.timeAt(p), 2));
      (last, soft) = (room.timeAt(p), room.soft(p));
    }
    // A line leaves its parents' exactly when it starts.
    final you = d.byId[d.youId]!;
    expect(room.bend(you, room.at(you.start)), closeTo(you.start, 1e-6));
  });

  test('names down the side never crowd, at any zoom', () {
    final (s, mum) = family();
    for (var i = 0; i < 200; i++) {
      write(s, mum, 'e$i', FuzzyDate.of(DateTime(2024, 1, 1).add(Duration(days: i * 5))));
    }
    final room = LinesRoom.roomy(buildLines(s, now: now));
    final (far, near) = room.zooms;
    expect(-room.start * far, lessThan(420), reason: 'pinched right out, all of it fits');
    for (final z in [far, .1, .3, 1.0, near]) {
      final marks = room.marks(z);
      expect(marks, isNotEmpty);
      for (var i = 1; i < marks.length; i++) {
        expect((marks[i - 1].at - marks[i].at) * z, greaterThanOrEqualTo(26));
      }
    }
  });

  test('quiet years name no months', () {
    final (s, mum) = family();
    for (var m = 1; m <= 11; m++) {
      write(s, mum, 'm$m', FuzzyDate.month(2026, m));
    }
    final marks = LinesRoom.roomy(buildLines(s, now: now)).marks(1);
    expect({for (final m in marks) if (m.month > 0) m.year}, {2026});
    expect([for (final m in marks) if (m.month == 0 && m.year < 2020 && m.year >= 1990) m.year % 5], everyElement(0));
  });

  test('writing something keeps you where you were', () {
    final (s, mum) = family();
    for (final y in [1999, 2010, 2020]) {
      write(s, mum, 'y$y', FuzzyDate.year(y));
    }
    final today = LinesController(data: buildLines(s, now: now), roomy: true);
    final there = LinesController(data: buildLines(s, now: now), roomy: true, at: 2010.5);
    final before = there.at;
    write(s, mum, 'new', FuzzyDate.month(2026, 6));
    today.data = buildLines(s, now: now);
    there.data = buildLines(s, now: now);
    expect(today.at, 0);
    expect(there.t, 2010.5);
    expect(there.at, lessThan(before));
    today.dispose();
    there.dispose();
  });

  test('an empty diary and a day-old one', () {
    final s = DiaryStore.memory(), room = LinesRoom.roomy(buildLines(s, now: now));
    expect(room.start, lessThan(-100));
    expect(room.memories, isEmpty);
    final p = s.addPerson('A friend');
    write(s, p, 'first', FuzzyDate.of(now));
    final one = LinesRoom.roomy(buildLines(s, now: now));
    expect(one.memories.single, inExclusiveRange(-200, -60));
    expect(one.start, lessThanOrEqualTo(-400));
  });

  test('ten years of writing every day is laid out in no time', () {
    final (s, mum) = family();
    for (var i = 0; i < 3650; i++) {
      write(s, mum, 'e$i', FuzzyDate.of(DateTime(2016, 12, 29).add(Duration(days: i))));
    }
    final d = buildLines(s, now: now), w = Stopwatch()..start();
    final room = LinesRoom.roomy(d)..marks(.02);
    expect(room.count, 3650);
    expect(-room.start * room.zooms.$1, closeTo(400, 1), reason: 'and still fits on a screen');
    expect(w.elapsedMilliseconds, lessThan(400));
  });
}
