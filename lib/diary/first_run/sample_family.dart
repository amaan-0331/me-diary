import '../model.dart';
import '../store.dart';

/// The made-up family the welcome plays before you've added anyone: Noor,
/// her parents and grandmother, a sister, a partner, a child and a friend,
/// with a memory or two each. It lives only in memory.
DiaryStore sampleFamily({DateTime? now}) {
  final today = now ?? DateTime.now();
  final s = DiaryStore.memory();
  final you = s.you
    ..name = 'Noor'
    ..since = FuzzyDate.month(today.year - 30, 3);
  s.putPerson(you);
  Person add(String name, int color, PersonGroup g, FuzzyDate since, {Left? left, FuzzyDate? leftAt}) {
    final p = s.addPerson(name, group: g, color: personColors[color].$1, since: since)
      ..left = left
      ..leftAt = leftAt;
    s.putPerson(p);
    return p;
  }

  final y = today.year;
  final nani = add('Nani', 3, PersonGroup.family, FuzzyDate.year(y - 85), left: Left.passed, leftAt: FuzzyDate.year(y - 7));
  final dad = add('Dad', 7, PersonGroup.family, FuzzyDate.year(y - 61));
  final mum = add('Mum', 0, PersonGroup.family, FuzzyDate.year(y - 58));
  final zara = add('Zara', 5, PersonGroup.family, FuzzyDate.month(y - 27, 6));
  final imran = add('Imran', 8, PersonGroup.family, FuzzyDate.month(y - 7, 4));
  final sami = add('Sami', 4, PersonGroup.family, FuzzyDate.month(y - 3, 9));
  final ali = add('Ali', 6, PersonGroup.friend, FuzzyDate.year(y - 18), left: Left.drifted, leftAt: FuzzyDate.year(y - 9));
  s.connect(nani.id, mum.id, Kind.parent);
  s.connect(dad.id, mum.id, Kind.partner, since: FuzzyDate.year(y - 33));
  for (final p in [mum, dad]) {
    s.connect(p.id, you.id, Kind.parent);
    s.connect(p.id, zara.id, Kind.parent);
  }
  s.connect(you.id, imran.id, Kind.partner, since: FuzzyDate.month(y - 7, 4));
  s.connect(you.id, sami.id, Kind.parent);
  s.connect(imran.id, sami.id, Kind.parent);
  s.connect(you.id, ali.id, Kind.friend, since: FuzzyDate.year(y - 18), until: FuzzyDate.year(y - 9));
  var n = 0;
  void memory(FuzzyDate d, List<Person> who) => s.putEntry(Entry(
        id: 'sample${n++}',
        date: d,
        written: today,
        text: ' ',
        people: [for (final p in who) p.id],
      ));
  memory(FuzzyDate.year(y - 24), [nani]);
  memory(FuzzyDate.year(y - 16), [ali]);
  memory(FuzzyDate.year(y - 12), [zara]);
  memory(FuzzyDate.month(y - 7, 6), [imran]);
  memory(FuzzyDate.month(y - 3, 9), [sami, imran]);
  memory(FuzzyDate.year(y - 1), [mum, dad]);
  return s;
}
