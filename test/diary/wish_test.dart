import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:me_diary/diary/model.dart';
import 'package:me_diary/diary/sky/wish.dart';
import 'package:me_diary/diary/store.dart';

void main() {
  final now = DateTime(2026, 12, 14, 21, 30);

  Future<DiaryStore> wrote(List<int> daysAgo) async {
    final s = DiaryStore(Directory.systemTemp.createTempSync('wish'), saves: false);
    await s.load();
    var i = 0;
    for (final d in daysAgo) {
      final w = now.subtract(Duration(days: d, hours: 1));
      s.putEntry(Entry(id: 'e${i++}', date: FuzzyDate.day(w.year, w.month, w.day), written: w, text: 'x'));
    }
    return s;
  }

  test('five of the last seven days, today among them, earns a meteor', () async {
    expect(wishEarned(await wrote([0, 1, 2, 4, 6]), now), isTrue);
  });

  test('not without writing today', () async {
    expect(wishEarned(await wrote([1, 2, 3, 4, 5, 6]), now), isFalse);
  });

  test('not with only four days', () async {
    expect(wishEarned(await wrote([0, 0, 1, 2, 3]), now), isFalse);
  });

  test('days older than a week don\'t count', () async {
    expect(wishEarned(await wrote([0, 1, 2, 3, 7, 9]), now), isFalse);
  });

  test('once a day', () async {
    final s = await wrote([0, 1, 2, 3, 4]);
    wishSeen(s, now);
    expect(wishEarned(s, now), isFalse);
    expect(wishEarned(s, now.add(const Duration(days: 1))), isFalse); // and tomorrow needs writing again
  });
}
