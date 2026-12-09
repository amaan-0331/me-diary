import 'dart:io';

import 'package:me_diary/diary/lines/layout.dart';
import 'package:me_diary/diary/model.dart';
import 'package:me_diary/diary/store.dart';
import 'package:flutter_test/flutter_test.dart';

/// The family from the Lines stress test: an ex before the partner, an
/// uncle who remarried, four generations, and a crowd of friends.
Future<(DiaryStore, Map<String, String>)> crowd() async {
  final s = DiaryStore(Directory.systemTemp.createTempSync('lines'));
  await s.load();
  s.putPerson(s.you
    ..name = 'Noor'
    ..since = const FuzzyDate.month(1994, 8));
  final ids = <String, String>{'You': s.you.id};
  String add(String name, PersonGroup g, FuzzyDate since, {Left? left, FuzzyDate? at}) {
    final p = s.addPerson(name, group: g, since: since)
      ..left = left
      ..leftAt = at;
    s.putPerson(p);
    return ids[name] = p.id;
  }

  const fam = PersonGroup.family, friend = PersonGroup.friend;
  final gggpa = add('Great-great-grandpa', fam, const FuzzyDate.year(1880), left: Left.passed, at: const FuzzyDate.year(1950));
  final ggpa = add('Great-grandpa', fam, const FuzzyDate.year(1910), left: Left.passed, at: const FuzzyDate.year(1982));
  final gpa = add('Grandpa', fam, const FuzzyDate.year(1938), left: Left.passed, at: const FuzzyDate.year(2009));
  final nana = add('Nana', fam, const FuzzyDate.year(1942), left: Left.passed, at: const FuzzyDate.year(2015));
  final dad = add('Dad', fam, const FuzzyDate.year(1962), left: Left.passed, at: const FuzzyDate.month(2020, 11));
  final mum = add('Mum', fam, const FuzzyDate.year(1966));
  final idris = add('Idris', fam, const FuzzyDate.month(1997, 2));
  final faisal = add('Faisal', fam, const FuzzyDate.year(1963));
  final sara = add('Sara', fam, const FuzzyDate.year(1965));
  final lina = add('Lina', fam, const FuzzyDate.year(1972));
  final rami = add('Rami', fam, const FuzzyDate.year(1991));
  final adam = add('Adam', friend, const FuzzyDate.year(2011));
  final yusuf = add('Yusuf', fam, const FuzzyDate.year(2016));
  final maya = add('Maya', fam, const FuzzyDate.day(2022, 5, 30));
  final theo = add('Theo', friend, const FuzzyDate.year(2012), left: Left.drifted, at: const FuzzyDate.year(2018));
  final you = s.you.id;
  s
    ..connect(gggpa, ggpa, Kind.parent)
    ..connect(ggpa, gpa, Kind.parent)
    ..connect(gpa, nana, Kind.partner, since: const FuzzyDate.year(1960))
    ..connect(gpa, mum, Kind.parent)
    ..connect(nana, mum, Kind.parent)
    ..connect(gpa, faisal, Kind.parent)
    ..connect(nana, faisal, Kind.parent)
    ..connect(dad, mum, Kind.partner, since: const FuzzyDate.year(1989))
    ..connect(mum, you, Kind.parent)
    ..connect(dad, you, Kind.parent)
    ..connect(mum, idris, Kind.parent)
    ..connect(dad, idris, Kind.parent)
    ..connect(faisal, sara, Kind.partner, since: const FuzzyDate.year(1989), until: const FuzzyDate.year(2001))
    ..connect(faisal, lina, Kind.partner, since: const FuzzyDate.year(2004))
    ..connect(faisal, rami, Kind.parent)
    ..connect(sara, rami, Kind.parent)
    ..connect(you, adam, Kind.partner, since: const FuzzyDate.year(2012), until: const FuzzyDate.year(2015))
    ..connect(you, yusuf, Kind.partner, since: const FuzzyDate.year(2017))
    ..connect(you, maya, Kind.parent)
    ..connect(yusuf, maya, Kind.parent)
    ..connect(you, theo, Kind.friend);
  for (var i = 0; i < 16; i++) {
    final f = add('Friend $i', friend, FuzzyDate.year(2000 + i), left: i.isEven ? Left.drifted : null, at: i.isEven ? FuzzyDate.year(2003 + i) : null);
    s.connect(you, f, Kind.friend);
  }
  add('Undated', friend, const FuzzyDate.year(2000));
  final undated = s.person(ids['Undated']!)!..since = null;
  s
    ..putPerson(undated)
    ..connect(you, undated.id, Kind.friend);
  return (s, ids);
}

void main() {
  late LinesData d;
  late Map<String, String> ids;
  final now = DateTime(2026, 12, 8);

  setUpAll(() async {
    final (s, i) = await crowd();
    ids = i;
    d = buildLines(s, now: now);
  });

  LinePerson l(String name) => d.byId[ids[name]]!;
  double x(String name, double t) => l(name).lane(t);

  test('you stay in the centre', () {
    for (var t = 1996.5; t < 2026; t += .5) {
      expect(x('You', t), 0);
    }
  });

  test('roots on the left, your own family on the right', () {
    expect(x('Mum', 2020), lessThan(0));
    expect(x('Idris', 2020), lessThan(0));
    expect(x('Nana', 2010), lessThan(0));
    expect(x('Maya', 2025), greaterThan(0));
    expect(x('Yusuf', 2016.3), greaterThan(0));
  });

  test('closer relations sit closer', () {
    expect(x('Mum', 2020).abs(), lessThan(x('Idris', 2020).abs()));
    expect(x('Idris', 2020).abs(), lessThan(x('Faisal', 2020).abs()));
    expect(x('Maya', 2025).abs(), lessThan(x('Friend 15', 2025).abs()));
  });

  test('every partnership twines in its own years', () {
    expect(d.coupleAt(ids['You']!, 2013.5)!.$1.other(ids['You']!), ids['Adam']);
    expect(d.coupleAt(ids['You']!, 2020)!.$1.other(ids['You']!), ids['Yusuf']);
    expect(x('Adam', 2013.5).abs(), lessThan(.05));
    expect(x('Yusuf', 2020).abs(), lessThan(.05));
    // A partner sits right next to you before you're together…
    expect(x('Yusuf', 2016.2), inInclusiveRange(.5, 1.6));
    // …and an ex moves outward afterwards, outside your children.
    expect(x('Adam', 2026), greaterThan(x('Maya', 2026) + .5));
    expect(d.coupleAt(ids['Faisal']!, 1995)!.$1.other(ids['Faisal']!), ids['Sara']);
    expect(d.coupleAt(ids['Faisal']!, 2010)!.$1.other(ids['Faisal']!), ids['Lina']);
    expect(d.coupleAt(ids['Faisal']!, 2002.5), isNull);
  });

  test('children grow out of their parents’ lines', () {
    final m = l('Maya');
    expect(m.lane(m.start), closeTo(0, .05), reason: 'out of you and Yusuf');
    final i = l('Idris');
    expect(i.lane(i.start), closeTo(x('Mum', i.start), .05));
    // A few months on, a baby already has a line (and a name) of its own.
    expect(m.lane(m.start + .25) - x('You', m.start + .25), greaterThan(.3));
  });

  test('lanes close up when people leave', () {
    final alive = d.people.where((p) => !p.isYou && p.aliveAt(2026)).length;
    final i = ((2026 - d.t0) / d.step).round();
    final used = d.extentMax[i] - d.extentMin[i];
    expect(used, lessThanOrEqualTo(alive + .01));
    expect(d.widest, lessThan(d.people.length - 10));
  });

  test('friends keep their side', () {
    for (final p in d.people.where((p) => p.name.startsWith('Friend'))) {
      for (var t = p.start + 2; t < (p.end ?? 2026); t += .25) {
        expect(p.lane(t).sign, p.side.toDouble(), reason: '${p.name} at $t');
      }
    }
  });

  test('the timeline reaches back three generations, no further', () {
    expect(d.minT, 1910);
  });

  test('a line with no date is marked as a guess', () {
    expect(l('Undated').dated, isFalse);
    expect(l('Mum').dated, isTrue);
  });
}
