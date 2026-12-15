import 'package:flutter_test/flutter_test.dart';
import 'package:me_diary/diary/model.dart';
import 'package:me_diary/diary/store.dart';
import 'package:me_diary/diary/suggest.dart';

import 'sample.dart';

void main() {
  late DiaryStore s;
  String id(String name) => s.people.firstWhere((p) => p.name == name).id;
  List<String> who(String text) => [for (final i in peopleIn(s, text)) s.person(i)!.name];

  setUp(() async => s = await sampleStore());

  group('people', () {
    test('by name, in the order they come up', () {
      expect(who('Chai with Zara, then Imran turned up late'), ['Zara', 'Imran']);
      expect(who('Summer at nana’s house'), ['Nana']);
      expect(who('zara!!'), ['Zara']);
      expect(who('Zarah and Imranullah'), isEmpty);
      expect(who('Nothing much today'), isEmpty);
    });

    test('by what they are to you', () {
      expect(who('My little sister called'), ['Aisha']);
      expect(who('Long walk with my wife'), ['Layla']);
      // Your parents are called Mom and Dad: "mum" finds Mom, not Dad.
      expect(who('mum made biryani'), ['Mom']);
      expect(who('Helped dad with the car'), ['Dad']);
      expect(who('Dinner with my parents'), unorderedEquals(['Dad', 'Mom']));
      // Grandpa is a grandfather by name, so grandma is Nana.
      expect(who('Called grandma'), ['Nana']);
    });

    test('not someone else’s, and not your own words for other things', () {
      expect(who('Her sister was there'), isEmpty);
      expect(who('My mother-in-law visited'), isEmpty);
      expect(who('Grandmothers everywhere'), isEmpty);
      expect(who('My cousin came over'), isEmpty);
    });

    test('a name that is also a word needs its capital', () {
      final will = s.addPerson('Will');
      s.putPerson(will);
      expect(peopleIn(s, 'I will go tomorrow'), isEmpty);
      expect(peopleIn(s, 'Will came over'), [will.id]);
      expect(peopleIn(s, 'with Will and Zara'), [will.id, id('Zara')]);
    });

    test('a first name finds the whole name, a nickname finds them too', () {
      final z = s.addPerson('Zainab Khan')..setNickname('Zaiii');
      s.putPerson(z);
      expect(peopleIn(s, 'zainab texted'), [z.id]);
      expect(peopleIn(s, 'Zaiii texted'), [z.id]);
    });

    test('a former partner is not your wife', () {
      final ex = s.addPerson('Noor');
      s.putPerson(ex);
      s.connect(s.you.id, ex.id, Kind.partner, until: const FuzzyDate.year(2020));
      expect(who('my wife'), ['Layla']);
    });
  });

  group('dates', () {
    // A Wednesday.
    final now = DateTime(2026, 12, 16, 21, 30);
    FuzzyDate? when(String text, {FuzzyDate? born}) => dateIn(text, now, born: born)?.date;

    test('days', () {
      expect(when('Yesterday was long'), const FuzzyDate.day(2026, 12, 15));
      expect(when('couldn’t sleep last night'), const FuzzyDate.day(2026, 12, 15));
      expect(when('the day before yesterday'), const FuzzyDate.day(2026, 12, 14));
      expect(when('three days ago'), const FuzzyDate.day(2026, 12, 13));
      expect(when('2 weeks ago'), const FuzzyDate.day(2026, 12, 2));
      expect(when('On Sunday we went out'), const FuzzyDate.day(2026, 12, 13));
      expect(when('Monday was rough'), const FuzzyDate.day(2026, 12, 14));
      expect(when('last Wednesday'), const FuzzyDate.day(2026, 12, 9));
    });

    test('not today, not what’s to come, not habits', () {
      expect(when('Wednesday again'), isNull);
      expect(when('next Sunday we go'), isNull);
      expect(when('every Sunday'), isNull);
      expect(when('this Friday'), isNull);
      expect(when('I may go in 2027'), isNull);
      expect(when('Today was good'), isNull);
    });

    test('months and years', () {
      expect(when('in March'), const FuzzyDate.month(2026, 3));
      expect(when('last December'), const FuzzyDate.month(2025, 12));
      expect(when('in December'), isNull);
      expect(when('I may not'), isNull);
      expect(when('back in March 2015'), const FuzzyDate.month(2015, 3));
      expect(when('last month'), const FuzzyDate.month(2026, 11));
      expect(when('last year'), const FuzzyDate.year(2025));
      expect(when('the summer of 2015'), const FuzzyDate.year(2015, YearPart.middle));
      expect(when('around 2010'), const FuzzyDate.around(2010));
      expect(when('late 2019'), const FuzzyDate.year(2019, YearPart.late));
      expect(when('in 2012 we moved'), const FuzzyDate.year(2012));
      expect(when('five years ago'), const FuzzyDate.around(2021));
      expect(when('in the 1990s'), isNull);
      expect(when('friends since 2010'), isNull);
    });

    test('ages, from when you were born', () {
      expect(when('when I was 12', born: const FuzzyDate.month(2000, 3)), const FuzzyDate.year(2012));
      expect(when('when I was twelve'), isNull);
    });

    test('the first said wins, with its words', () {
      final h = dateIn('Yesterday, not on Sunday', now)!;
      expect(h.date, const FuzzyDate.day(2026, 12, 15));
      expect(h.said, 'Yesterday');
    });
  });
}
