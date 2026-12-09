import 'dart:io';

import 'package:me_diary/diary/model.dart';
import 'package:me_diary/diary/store.dart';

/// The family from the design: grandparents, parents, a sister, a partner
/// and three friends, with a few memories.
Future<DiaryStore> sampleStore({Directory? dir}) async {
  final s = DiaryStore(dir ?? Directory.systemTemp.createTempSync('diary'));
  await s.load();
  final you = s.you..since = const FuzzyDate.month(2000, 3);
  s.putPerson(you);
  Person add(String name, int color, PersonGroup g, FuzzyDate since, {Left? left, FuzzyDate? leftAt}) {
    final p = s.addPerson(name, group: g, color: personColors[color].$1, since: since)
      ..left = left
      ..leftAt = leftAt;
    s.putPerson(p);
    return p;
  }

  final grandpa = add('Grandpa', 3, PersonGroup.family, const FuzzyDate.year(1940), left: Left.passed, leftAt: const FuzzyDate.month(2009, 5));
  final nana = add('Nana', 4, PersonGroup.family, const FuzzyDate.year(1942));
  final dad = add('Dad', 7, PersonGroup.family, const FuzzyDate.year(1968));
  final mom = add('Mom', 0, PersonGroup.family, const FuzzyDate.year(1970));
  final aisha = add('Aisha', 1, PersonGroup.family, const FuzzyDate.month(2004, 4));
  final layla = add('Layla', 6, PersonGroup.family, const FuzzyDate.month(2019, 8));
  final sam = add('Sam', 8, PersonGroup.friend, const FuzzyDate.month(2007, 9), left: Left.drifted, leftAt: const FuzzyDate.month(2016, 5));
  final imran = add('Imran', 2, PersonGroup.friend, const FuzzyDate.month(2012, 3));
  final zara = add('Zara', 5, PersonGroup.friend, const FuzzyDate.month(2016, 6));
  s.connect(grandpa.id, nana.id, Kind.partner, since: const FuzzyDate.year(1960));
  s.connect(nana.id, mom.id, Kind.parent, since: const FuzzyDate.year(1970));
  s.connect(dad.id, mom.id, Kind.partner, since: const FuzzyDate.month(1996, 3));
  s.connect(mom.id, you.id, Kind.parent);
  s.connect(dad.id, you.id, Kind.parent);
  s.connect(mom.id, aisha.id, Kind.parent);
  s.connect(you.id, layla.id, Kind.partner, since: const FuzzyDate.month(2023, 2));
  s.connect(you.id, sam.id, Kind.friend);
  s.connect(you.id, imran.id, Kind.friend);
  s.connect(you.id, zara.id, Kind.friend);
  var n = 0;
  // Recent entries follow today's date, so Today and "On this day" always have something.
  final today = DateTime.now();
  FuzzyDate daysAgo(int d) => FuzzyDate.of(DateTime(today.year, today.month, today.day - d));
  void write(FuzzyDate d, String text, List<Person> who, {int? minute, String? place, Feeling? feeling}) => s.putEntry(Entry(
        id: 'e${n++}',
        date: d,
        minute: minute,
        written: DateTime(today.year, today.month, today.day, 12, n),
        text: text,
        people: [for (final p in who) p.id],
        place: place,
        feeling: feeling,
      ));
  write(const FuzzyDate.month(2004, 6), 'Aisha came home from the hospital. She was so small.', [aisha]);
  write(const FuzzyDate.around(2007), 'Grandpa taught me to ride a bike on the lane behind his house.', [grandpa]);
  write(const FuzzyDate.year(2009, YearPart.middle), 'Sam and I built a raft. It sank in eleven seconds.', [sam]);
  write(const FuzzyDate.around(2011), 'Summer at Nana’s. Mango every afternoon, card games every night.', [nana]);
  write(const FuzzyDate.year(2014, YearPart.middle), 'The coast trip. No plan, one cassette that only played side B.', [imran]);
  write(const FuzzyDate.month(2016, 8), 'Met Zara at the library quiz night. We lost, badly.', [zara]);
  write(const FuzzyDate.month(2023, 2), 'Layla said yes. I forgot my own phone number for an hour.', [layla], feeling: const Feeling(.8, .75, ['Joyful', 'In love']));
  write(const FuzzyDate.month(2023, 8), 'Results day. Dad pretended not to be nervous.', [dad]);
  write(FuzzyDate.of(DateTime(today.year - 1, today.month, today.day)), 'First night in the new flat. Nothing unpacked except the kettle, and somehow that was enough.', [mom], minute: 22 * 60 + 5, place: 'The new flat');
  write(daysAgo(3), 'Finally fixed the clock widget. Sat with tea for ten minutes just watching it tick.', [], minute: 19 * 60 + 40, feeling: Feeling.word('Calm'));
  write(daysAgo(1), 'Long walk with Zara after work. She moves to Melbourne in March and I keep pretending it’s further off than it is.', [zara], minute: 22 * 60 + 12, feeling: const Feeling(-.45, -.5, ['Sad', 'Tender']));
  write(daysAgo(0), 'Dinner at Nana’s. She made the lentil soup again and told the story about the radio for the fourth time this year. I didn’t mind at all.', [nana], minute: 21 * 60 + 41, place: 'Nana’s house', feeling: const Feeling(.75, -.3, ['Grateful', 'Nostalgic']));
  await s.flush();
  return s;
}
