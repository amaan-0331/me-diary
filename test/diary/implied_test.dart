import 'dart:io';

import 'package:me_diary/diary/lines/implied.dart';
import 'package:me_diary/diary/model.dart';
import 'package:me_diary/diary/store.dart';
import 'package:flutter_test/flutter_test.dart';

import 'sample.dart';

/// The sample family: Grandpa and Nana are partners, Nana is Mom's parent;
/// Mom and Dad are partners and your parents; Aisha is Mom's child only.
void main() {
  late DiaryStore s;
  String id(String name) => name == 'You' ? s.you.id : s.people.firstWhere((p) => p.name == name).id;
  Connection link(String a, String b, Kind kind, {FuzzyDate? since}) => Connection(id: 'main', a: a, b: b, kind: kind, since: since);

  /// Each offer as "parent:Mom>Aisha ✓" for short, readable expectations.
  List<String> offers(Connection main) {
    String name(String x) => x == newPersonId ? 'New' : (s.person(x)!.isYou ? 'You' : s.person(x)!.name);
    return [for (final i in implied(s, main)) '${i.kind.name}:${name(i.a)}>${name(i.b)}${i.on ? ' ✓' : ''}'];
  }

  setUp(() async => s = await sampleStore());

  test('a new sibling is a child of your parents, with no sibling link needed', () {
    final main = link(id('You'), newPersonId, Kind.sibling);
    expect(offers(main), ['parent:Mom>New ✓', 'parent:Dad>New ✓']);
    final ticked = [for (final i in implied(s, main)) i.toConnection()];
    expect(sharedParents(s, id('You'), newPersonId, ticked), {id('Mom'), id('Dad')});
  });

  test('a sibling who already shares one parent gets the other', () {
    expect(offers(link(id('You'), id('Aisha'), Kind.sibling)), ['parent:Dad>Aisha ✓']);
  });

  test('a child of one partner is offered to the other', () {
    // From Mom's page: Mom is the new child's parent.
    expect(offers(link(id('Mom'), newPersonId, Kind.parent)), ['parent:Dad>New ✓']);
    // From the child's side, the same: Zain is Dad's child, so Mom too.
    final zain = s.addPerson('Zain', group: PersonGroup.family);
    expect(offers(link(id('Dad'), zain.id, Kind.parent)), ['parent:Mom>Zain ✓']);
  });

  test('a new parent is offered the child’s siblings', () {
    final uncle = s.addPerson('Uncle', group: PersonGroup.family);
    s.connect(id('Nana'), uncle.id, Kind.parent);
    // Grandpa, Mom's parent: Mom already has Nana, so no other parent is
    // guessed, but her brother is Grandpa's child too.
    expect(offers(link(id('Grandpa'), id('Mom'), Kind.parent)), ['parent:Grandpa>Uncle ✓']);
  });

  test('a second parent adds nothing that is already there', () {
    // Adding Dad to Aisha, who only has Mom: you already have Dad.
    expect(offers(link(id('Dad'), id('Aisha'), Kind.parent)), isEmpty);
  });

  test('a third parent is offered the siblings unticked', () {
    final step = s.addPerson('Sami', group: PersonGroup.family);
    expect(offers(link(step.id, id('You'), Kind.parent)), ['parent:Sami>Aisha']);
  });

  test('a new partner becomes the other parent, unless the child came first', () {
    final sami = s.addPerson('Sami', group: PersonGroup.family);
    // Aisha (2004) has only Mom; you have two parents and aren't offered.
    expect(offers(link(id('Mom'), sami.id, Kind.partner)), ['parent:Sami>Aisha ✓']);
    final later = implied(s, link(id('Mom'), sami.id, Kind.partner, since: const FuzzyDate.year(2012)));
    expect(later.single.on, isFalse);
    expect(later.single.why, 'Born before they were together');
  });

  test('a partner’s other partners are only guessed when the dates fit', () {
    final ex = s.addPerson('Ex', group: PersonGroup.family);
    s.connect(id('Mom'), ex.id, Kind.partner, since: const FuzzyDate.year(1990), until: const FuzzyDate.year(1994));
    final kid = s.addPerson('Kid', group: PersonGroup.family, since: const FuzzyDate.year(2006));
    final offered = implied(s, link(id('Mom'), kid.id, Kind.parent, since: kid.since));
    expect([for (final i in offered) (s.person(i.a)!.name, i.on, i.why)], [('Dad', true, null), ('Ex', false, 'Born after they parted')]);
  });

  test('siblings with no parents on record are linked to each other', () async {
    s = DiaryStore(Directory.systemTemp.createTempSync('diary'));
    await s.load();
    final bro = s.addPerson('Bro', group: PersonGroup.family);
    s.connect(s.you.id, bro.id, Kind.sibling);
    expect(offers(link(s.you.id, newPersonId, Kind.sibling)), ['sibling:Bro>New ✓']);
  });

  test('nothing already there, and no one their own ancestor', () {
    // Nana is Mom's parent; calling Nana Mom's sibling offers nothing odd.
    expect(offers(link(id('Mom'), id('Nana'), Kind.sibling)), isEmpty);
    // Friends and others imply nothing.
    expect(offers(link(id('You'), newPersonId, Kind.friend)), isEmpty);
  });
}
