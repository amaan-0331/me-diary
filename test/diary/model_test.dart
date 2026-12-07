import 'dart:io';

import 'package:amn/diary/lines/layout.dart';
import 'package:amn/diary/model.dart';
import 'package:amn/diary/store.dart';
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

  test('the diary survives a save and a reload', () async {
    final dir = Directory.systemTemp.createTempSync('diary');
    final s = await sampleStore(dir: dir);
    final again = DiaryStore(dir);
    await again.load();
    expect(again.entries.length, s.entries.length);
    expect(again.people.map((p) => p.name), s.people.map((p) => p.name));
    expect(again.connections.length, s.connections.length);
    expect(again.entries.first.text, startsWith('Dinner at Nana'));
    expect(again.entries.first.mood, Mood.grateful);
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

  test('search finds words, people and places', () async {
    final s = await sampleStore();
    expect(s.search(query: 'raft').single.text, contains('raft'));
    expect(s.search(query: 'zara').length, 2);
    expect(s.search(place: 'Nana’s house').length, 1);
    expect(s.search(mood: Mood.calm).length, 1);
    expect(s.onThisDay(DateTime(2026, 12, 7)).single.date.year, 2025);
  });

  test('lines: partners share a slot, children branch from parents', () async {
    final s = await sampleStore();
    final d = buildLines(s, now: DateTime(2026, 12, 7));
    LinePerson l(String name) => d.people.firstWhere((p) => p.name == name);
    expect(d.slots, 7);
    expect(l('Grandpa').slot, l('Nana').slot);
    expect(l('Dad').slot, l('Mom').slot);
    expect(l('You').slot, l('Layla').slot);
    expect(l('Grandpa').slot, 0);
    expect(l('Mom').slot, 1);
    expect(l('You').from, 1);
    expect(l('Aisha').from, 1);
    expect(l('You').side, -1);
    expect(l('Grandpa').end, closeTo(2009.37, .01));
    expect(l('Grandpa').unionEnd, closeTo(2009.37, .01));
    expect(['Sam', 'Imran', 'Zara'].map((n) => l(n).slot), [4, 5, 6]);
    expect(d.memories.length, 11);
    expect(d.minT, 1996);
  });
}
