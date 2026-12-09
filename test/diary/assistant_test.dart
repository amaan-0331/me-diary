import 'package:me_diary/diary/lines/assistant.dart';
import 'package:me_diary/diary/lines/layout.dart';
import 'package:me_diary/diary/model.dart';
import 'package:me_diary/diary/store.dart';
import 'package:flutter_test/flutter_test.dart';

import 'sample.dart';

/// Replies from an assistant, read against the sample family (Grandpa and
/// Nana, Mom and Dad, Aisha, Layla, and friends Sam, Imran and Zara).
void main() {
  final now = DateTime(2026, 12, 8);
  late DiaryStore s;
  String id(String name) => s.people.firstWhere((p) => p.name == name).id;

  setUp(() async => s = await sampleStore());

  test('dates read as exactly as they were written', () {
    expect(readReplyDate(2003), const FuzzyDate.year(2003));
    expect(readReplyDate('2003'), const FuzzyDate.year(2003));
    expect(readReplyDate('2003-05'), const FuzzyDate.month(2003, 5));
    expect(readReplyDate('2003-05-17'), const FuzzyDate.day(2003, 5, 17));
    expect(readReplyDate('Early 2003'), const FuzzyDate.year(2003, YearPart.early));
    expect(readReplyDate('mid 2003'), const FuzzyDate.year(2003, YearPart.middle));
    expect(readReplyDate('around 2003'), const FuzzyDate.around(2003));
    expect(readReplyDate(null), isNull);
    expect(() => readReplyDate('2003-13'), throwsFormatException);
    expect(() => readReplyDate('2003-02-30'), throwsFormatException);
    expect(() => readReplyDate('spring'), throwsFormatException);
    for (final d in const [FuzzyDate.year(1990), FuzzyDate.month(1990, 2), FuzzyDate.day(1990, 2, 3), FuzzyDate.year(1990, YearPart.late), FuzzyDate.around(1990)]) {
      expect(readReplyDate(replyDate(d)), d, reason: d.label);
    }
  });

  test('a fresh diary takes a whole family from a reply with talk around it', () async {
    final fresh = DiaryStore(s.dir.createTempSync());
    await fresh.load();
    const reply = '''
Here's your file! Paste it into AMN.

```json
{
  "amn": "lines",
  "you": { "name": "Noor", "born": "1994-08" },
  "people": [
    { "id": "mum", "name": "Mum", "group": "family", "born": 1966 },
    { "id": "dad", "name": "Dad", "born": 1962, "died": "2020-11" },
    { "id": "idris", "name": "Idris", "group": "family", "born": "1997-02-14" },
    { "id": "theo", "name": "Theo", "group": "friend", "met": "early 2012", "drifted": 2018, "color": "teal" },
    { "id": "ms", "name": "Ms Okafor", "met": 2008 },
  ],
  "connections": [
    { "kind": "partner", "a": "mum", "b": "dad", "since": 1989 },
    { "kind": "parent", "a": "mum", "b": "you" },
    { "kind": "parent", "a": "dad", "b": "you" },
    { "kind": "parent", "a": "mum", "b": "idris" },
    { "kind": "parent", "a": "dad", "b": "idris" },
    { "kind": "friend", "a": "you", "b": "theo", "since": "early 2012", "until": 2018 },
    { "kind": "other", "a": "you", "b": "ms", "label": "Teacher", "since": 2008 }
  ]
}
```

Let me know if you want to add more.''';
    final r = readReply(fresh, reply, now: now);
    expect(r.leftOut, isEmpty);
    expect(r.youChanges, ['Name: Noor', 'Born August 1994']);
    expect([for (final p in r.added) p.name], ['Mum', 'Dad', 'Idris', 'Theo', 'Ms Okafor']);
    expect(r.links, hasLength(7));
    r.applyTo(fresh);

    Person p(String name) => fresh.people.firstWhere((p) => p.name == name);
    expect(fresh.you.name, 'Noor');
    expect(fresh.you.since, const FuzzyDate.month(1994, 8));
    expect(p('Dad').group, PersonGroup.family, reason: 'from the parent and partner links');
    expect(p('Dad').left, Left.passed);
    expect(p('Dad').leftAt, const FuzzyDate.month(2020, 11));
    expect(p('Theo').group, PersonGroup.friend);
    expect(p('Theo').since, const FuzzyDate.year(2012, YearPart.early));
    expect(p('Theo').left, Left.drifted);
    expect(p('Theo').color, personColors.firstWhere((c) => c.$2 == 'Teal').$1);
    expect(p('Ms Okafor').group, PersonGroup.other, reason: 'only an "other" link');
    expect(fresh.relationToYou(p('Mum').id), 'Your parent');
    expect(fresh.siblingsOf(fresh.you.id), [p('Idris').id]);
    expect(fresh.connections.firstWhere((c) => c.kind == Kind.other).label, 'Teacher');
    // And it draws.
    final lines = buildLines(fresh, now: now);
    expect(lines.byId[p('Theo').id]!.end, closeTo(2018.5, .01));
  });

  test('a later reply builds on who is already there', () {
    final text = assistantInstructions(s);
    expect(text, contains('"id": "${id('Mom')}"'));
    expect(text, isNot(contains('{{already}}')));

    final reply = '''
{
  "people": [
    { "id": "${id('Nana')}", "name": "Nana", "group": "family", "born": 1942, "died": 2024 },
    { "id": "${id('Mom')}", "name": "Mom", "group": "family", "born": 1970 },
    { "id": "khalid", "name": "Khalid", "group": "family", "born": 1972 },
    { "id": "rania", "name": "Rania", "group": "family", "born": 2001 }
  ],
  "connections": [
    { "kind": "parent", "a": "${id('Nana')}", "b": "khalid" },
    { "kind": "parent", "a": "Khalid", "b": "rania" },
    { "kind": "parent", "a": "${id('Mom')}", "b": "you" },
    { "kind": "friend", "a": "you", "b": "${id('Zara')}" }
  ]
}''';
    final r = readReply(s, reply, now: now);
    expect([for (final p in r.added) p.name], ['Khalid', 'Rania']);
    expect([for (final p in r.changed) '${p.name}: ${p.changes.join(', ')}'], ['Nana: Passed away 2024'], reason: 'Mom is unchanged');
    expect(r.links, hasLength(2), reason: 'a link by name works');
    expect(r.already, 2);
    final before = s.people.length;
    r.applyTo(s);
    expect(s.people.length, before + 2);
    expect(s.person(id('Nana'))!.left, Left.passed);
    expect(s.relationToYou(id('Khalid')), 'Your aunt or uncle');
  });

  test('nicknames go out with the instructions and come back in replies', () {
    s.putPerson(s.person(id('Layla'))!..setNickname('Lulu'));
    expect(assistantInstructions(s), contains('"nickname": "Lulu"'));

    final reply = '''
{
  "people": [
    { "id": "${id('Mom')}", "name": "Mom", "nickname": "Mama", "group": "family" },
    { "id": "${id('Layla')}", "name": "Layla", "group": "family" },
    { "id": "zainab", "name": "Zainab", "nickname": "Zaiii", "group": "friend", "met": 2015 },
    { "id": "omar", "name": "Omar", "nickname": "Omar", "group": "friend", "met": 2016 }
  ],
  "connections": [
    { "kind": "friend", "a": "Lulu", "b": "Zaiii", "since": 2015 }
  ]
}''';
    final r = readReply(s, reply, now: now);
    expect([for (final p in r.changed) '${p.name}: ${p.changes.join(', ')}'], ['Mom: Called Mama'], reason: 'Layla keeps Lulu when the reply leaves it out');
    expect([for (final p in r.added) '${p.name}/${p.nickname}'], ['Zainab/Zaiii', 'Omar/null']);
    expect(r.links.where((l) => {l.a, l.b}.containsAll({id('Layla'), 'zainab'})), hasLength(1), reason: 'connections can name people by nickname');
    r.applyTo(s);
    expect(s.person(id('Zainab'))!.called, 'Zaiii');
    expect(s.person(id('Mom'))!.called, 'Mama');
    expect(s.person(id('Layla'))!.nickname, 'Lulu');
  });

  test('what can’t be used is left out and said why', () {
    const reply = '''
{
  "people": [
    { "id": 1, "name": "Ben", "group": "friend", "met": "summer" },
    { "id": 2, "name": "" },
    { "id": 3, "name": "Lonely", "group": "friend", "met": 2010 },
    { "id": 4, "name": "Future", "group": "friend", "met": 2031 }
  ],
  "connections": [
    { "kind": "friend", "a": 0, "b": 1, "since": 2015, "until": 2012 },
    { "kind": "friend", "a": 0, "b": 4 },
    { "kind": "cousin", "a": 0, "b": 3 },
    { "kind": "friend", "a": 0, "b": 9 },
    { "kind": "partner", "a": 1, "b": 1 }
  ]
}''';
    final r = readReply(s, reply, now: now);
    expect([for (final p in r.added) p.name], ['Ben', 'Lonely', 'Future']);
    expect(r.links.any((l) => l.a == 'you' && l.b == '3' && l.kind == Kind.friend), isTrue, reason: 'someone with no connection joins you');
    expect(r.added.first.since, isNull);
    expect(r.links.first.until, isNull, reason: 'the 2012 end is before the 2015 start');
    expect(r.leftOut, [
      'When you met Ben: “summer” isn’t a date Me can read',
      'Someone with no name (“2”)',
      'When you met Future: 2031 is still to come',
      'you & Ben: it ends before it begins, so the end is left off',
      'A connection of a kind Me doesn’t have (“cousin”)',
      'A friend connection to “9”, who isn’t in the reply',
      'A connection from Ben to Ben',
    ]);
  });

  test('something that isn’t a reply says so', () {
    expect(() => readReply(s, 'Sure! Who were your parents?', now: now), throwsFormatException);
    expect(() => readReply(s, '{"people": [', now: now), throwsFormatException);
    expect(() => readReply(s, '{"amn": "lines", "people": []}', now: now), throwsFormatException);
  });

  test('a preview changes only the draft', () {
    final r = readReply(s, '{"people":[{"id":"x","name":"Xan","group":"friend","met":2020}],"connections":[{"kind":"friend","a":"you","b":"x","since":2020}]}', now: now);
    final before = s.people.length, rev = s.revision;
    final draft = DiaryStore.draft(s);
    final ids = <String, String>{};
    final touched = r.applyTo(draft, ids: ids);
    expect(draft.people.length, before + 1);
    expect(touched, contains(ids['x']));
    expect(s.people.length, before);
    expect(s.revision, rev);
  });
}
