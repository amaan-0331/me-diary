import 'dart:io';

import 'package:me_diary/diary/lines/layout.dart';
import 'package:me_diary/diary/model.dart';
import 'package:me_diary/diary/store.dart';
import 'package:flutter_test/flutter_test.dart';

import 'sample.dart';

void main() {
  test('fuzzy dates read the way you said them', () {
    expect(const FuzzyDate.day(2014, 6, 14).label, '14 June 2014');
    expect(const FuzzyDate.month(2014, 6).label, 'June 2014');
    expect(const FuzzyDate.year(2014, YearPart.middle).label, 'Mid 2014');
    expect(const FuzzyDate.around(2014).label, 'Around 2014');
    expect(const FuzzyDate.year(2014).t, 2014.5);
    expect(const FuzzyDate.month(2014, 1).t, closeTo(2014.04, .01));
    expect(FuzzyDate.fromJson(const FuzzyDate.around(1999).toJson()), const FuzzyDate.around(1999));
    expect(FuzzyDate.fromJson(const FuzzyDate.year(1999, YearPart.late).toJson()), const FuzzyDate.year(1999, YearPart.late));
  });

  test('quick notes wait in the inbox until the diary takes them in', () async {
    final dir = Directory.systemTemp.createTempSync('diary');
    final s = await sampleStore(dir: dir);
    await s.flush();
    final count = s.entries.length;

    // The quick note: a read-only copy of the diary, a new person, a note.
    final quick = DiaryStore(dir, saves: false);
    await quick.load();
    final rania = quick.addPerson('Rania');
    final now = DateTime(2026, 12, 8, 20, 30);
    final note = Entry(id: DiaryStore.newId(), date: FuzzyDate.of(now), minute: 1230, written: now, text: 'Sunset', people: [rania.id], feeling: Feeling.word('Calm'));
    await quick.putInInbox(note, people: [rania]);
    // Saved again later (left for the photo picker, then Save): still one note.
    await quick.putInInbox(note..text = 'Sunset from the balcony', people: [rania]);

    // The open diary takes it in; nothing written by the read-only copy.
    expect(await s.takeInbox(), isTrue);
    expect(s.entries.length, count + 1);
    expect(s.entry(note.id)!.text, 'Sunset from the balcony');
    expect(s.person(rania.id)!.name, 'Rania');
    expect(s.inboxDir.listSync(), isEmpty);
    expect(await s.takeInbox(), isFalse);

    // Opening the diary also takes in whatever is waiting.
    final later = Entry(id: DiaryStore.newId(), date: FuzzyDate.of(now), written: now, text: 'Another');
    await quick.putInInbox(later);
    final reopened = DiaryStore(dir);
    await reopened.load();
    expect(reopened.entries.length, count + 2);
    expect(reopened.inboxDir.listSync(), isEmpty);
    final fromDisk = DiaryStore(dir);
    await fromDisk.load();
    expect(fromDisk.entry(later.id)?.text, 'Another');
  });

  test('the diary survives a save and a reload', () async {
    final dir = Directory.systemTemp.createTempSync('diary');
    final s = await sampleStore(dir: dir);
    final again = DiaryStore(dir);
    await again.load();
    expect(again.entries.length, s.entries.length);
    expect(again.people.map((p) => p.name), s.people.map((p) => p.name));
    expect(again.connections.length, s.connections.length);
    expect(again.entries.first.text, startsWith('Dinner at Nana'));
    expect(again.entries.first.feeling?.words, ['Grateful', 'Nostalgic']);
    expect(again.entries.first.feeling?.corner, Corner.easy);
  });

  test('feelings: old single moods read as a spot and their word', () {
    final now = DateTime(2025, 3, 1);
    Entry old(String mood) => Entry.fromJson({...Entry(id: 'e', date: FuzzyDate.of(now), written: now).toJson(), 'mood': mood});
    expect(old('low').feeling?.words, ['Down']);
    expect(old('low').feeling?.corner, Corner.low);
    expect(old('angry').feeling?.words, ['Frustrated']);
    expect(old('calm').feeling?.corner, Corner.easy);
    expect(old('nonsense').feeling, isNull);

    // Saved again, it's a feeling and stays one.
    final f = Entry.fromJson(old('joyful').toJson()).feeling!;
    expect(f.words, ['Joyful']);
    expect(f.corner, Corner.bright);
    expect(Entry.fromJson(old('joyful').toJson()).toJson().containsKey('mood'), isFalse);

    // Words nearest a spot come first.
    expect(wordsNear(-.25, -.8, count: 1), ['Tired']);
    expect(const Feeling(.6, .6).label, 'Bright');
  });

  test('a nickname: what you call someone, beside their name', () async {
    final s = await sampleStore();
    final layla = s.people.firstWhere((p) => p.name == 'Layla');
    expect(layla.called, 'Layla', reason: 'no nickname: their name');

    layla.setNickname('  Lulu ');
    s.putPerson(layla);
    expect(layla.called, 'Lulu');
    expect(Person.fromJson(layla.toJson()).nickname, 'Lulu');
    expect(s.describe(s.you), 'With Lulu since 2023');
    expect(layla.matches('lul') && layla.matches('lay'), isTrue);
    expect(layla.isNamed('lulu') && layla.isNamed('layla') && !layla.isNamed('lu'), isTrue);
    expect(s.search(query: 'lulu'), s.search(person: layla.id), reason: 'entries are found by either name');
    expect(buildLines(s).byId[layla.id]!.name, 'Lulu', reason: 'their line says what you call them');

    // Empty, or just their name again, is no nickname.
    layla.setNickname('layla');
    expect(layla.nickname, isNull);
    layla.setNickname(' ');
    expect(layla.nickname, isNull);
    expect(layla.toJson().containsKey('nickname'), isFalse);
  });

  test('relations to you are worked out from connections', () async {
    final s = await sampleStore();
    String? rel(String name) => s.relationToYou(s.people.firstWhere((p) => p.name == name).id);
    expect(rel('Mom'), 'Your parent');
    expect(rel('Nana'), 'Your grandparent');
    expect(rel('Aisha'), 'Your sibling');
    expect(rel('Layla'), 'Your partner');
    expect(rel('Zara'), 'Friend');
    expect(rel('Grandpa'), 'Your grandparent');
    expect(s.describe(s.you), 'With Layla since 2023');
  });

  test('a partner came into your life when you met, not when they were born', () async {
    final s = await sampleStore();
    String id(String name) => s.people.firstWhere((p) => p.name == name).id;
    expect(s.metYou(id('Layla'))?.year, 2023, reason: 'the partner link, not her own start');
    expect(s.metYou(id('Mom')), isNull, reason: 'parents are there from their line');
    expect(s.metYou(id('Aisha')), isNull);
    expect(s.metYou(s.you.id), isNull, reason: 'you didn’t meet yourself');
  });

  test('search finds words, people and places', () async {
    final s = await sampleStore();
    expect(s.search(query: 'raft').single.text, contains('raft'));
    expect(s.search(query: 'zara').length, 2);
    expect(s.search(place: 'Nana’s house').length, 1);
    expect(s.search(corner: Corner.easy).length, 2);
    expect(s.search(feeling: 'Calm').length, 1);
    expect(s.search(query: 'nostalgic').length, 1);
    final now = DateTime.now();
    expect(s.onThisDay(now).single.date.year, now.year - 1);
  });

  test('what you ask not to be brought up isn’t, and is still in the diary', () async {
    final dir = Directory.systemTemp.createTempSync('hush'), s = await sampleStore(dir: dir), now = DateTime.now();
    final e = s.onThisDay(now).single, who = s.person(e.people.first)!;
    s.hushEntry(e.id, true);
    expect(s.onThisDay(now), isEmpty);
    expect(s.entry(e.id), isNotNull);
    expect(s.onDay(now.month, now.day), contains(e));
    s.hushEntry(e.id, false);
    expect(s.onThisDay(now), [e]);

    s.hushPerson(who.id, true);
    expect(s.onThisDay(now), isEmpty);
    // It holds after a restart.
    await s.flush();
    final again = DiaryStore(dir);
    await again.load();
    expect(again.onThisDay(now), isEmpty);
    expect(again.hushedPeople.single.id, who.id);
    again.hushPerson(who.id, false);
    expect(again.onThisDay(now).single.id, e.id);
    expect(again.settings.keys.where((k) => k.startsWith('hush')), isEmpty);
  });

  test('lines: you in the middle, roots left, partners twined', () async {
    final s = await sampleStore();
    final d = buildLines(s);
    LinePerson l(String name) => d.people.firstWhere((p) => p.name == name);
    final you = l('You'), mom = l('Mom');
    expect(you.lane(2015), 0);
    expect(mom.lane(2015), lessThan(0));
    expect(l('Aisha').lane(2015), lessThan(mom.lane(2015)), reason: 'a sibling sits past a parent');
    expect(d.coupleAt(mom.id, 2015)!.$1.other(mom.id), l('Dad').id);
    expect(d.coupleAt(you.id, 2025)!.$1.other(you.id), l('Layla').id);
    expect(you.lane(you.start), closeTo(mom.lane(you.start), .05), reason: 'you grow out of your parents');
    expect(l('Grandpa').end, closeTo(2009.37, .01));
    expect(d.coupleAt(l('Grandpa').id, 2009.5)!.$2, lessThan(1), reason: 'the rope comes apart at his death');
    expect(d.memories.length, 12);
    expect(d.memories.where((m) => m.who == you.id).length, 1, reason: 'the one with nobody else in it is on your line');
    expect(d.minT, 1940);
  });
}
