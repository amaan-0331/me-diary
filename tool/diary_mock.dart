// The whole diary app with a made-up family's diary already written in it,
// for test phones. It's kept on the phone like a real one, so writing,
// editing and restarting all work; the made-up entries go in only when there
// is no diary yet. No update checks.
//
//   flutter build apk --release --target-platform android-arm64 \
//     -t tool/diary_mock.dart --dart-define=SENTRY_DSN=
//
// The empty SENTRY_DSN keeps a test phone out of the crash reports.
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:me_diary/diary/ai/ai.dart';
import 'package:me_diary/diary/ai/talk_ai.dart';
import 'package:me_diary/diary/model.dart';
import 'package:me_diary/diary/store.dart';
import 'package:me_diary/diary/valley/on.dart';
import 'package:me_diary/diary/valley/valley_intro.dart';
import 'package:me_diary/main.dart' as app;
import 'package:me_diary/telemetry/telemetry.dart';
import 'package:path_provider/path_provider.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final dir = Directory('${(await getApplicationDocumentsDirectory()).path}/diary'), file = File('${dir.path}/diary.json');
  if (!file.existsSync()) {
    await dir.create(recursive: true);
    await file.writeAsString(jsonEncode(mockDiary().toJson()), flush: true);
  }
  Telemetry.run(() {
    Ai.init();
    TalkAi.init();
    runApp(const DiaryScope(child: app.MeApp()));
  });
}

@pragma('vm:entry-point')
void quickNote() => app.quickNote();

/// The made-up family's diary, about eight years of it, with the valley on.
DiaryStore mockDiary({DateTime? now}) {
  final s = sampleValley(now: now), today = now ?? DateTime.now(), who = {for (final p in s.people) p.name: p.id};
  // The family's own memories come without words.
  const words = [
    'Nani taught me to roll chapatis. Mine came out shaped like countries.',
    'Ali and I walked home the long way and talked about everything.',
    'Zara’s school play. She had one line and said it twice.',
    'Imran and I missed the last train and didn’t mind at all.',
    'Brought Sami home. We drove at twenty the whole way.',
    'Mum and Dad’s anniversary lunch. They still argue over the bill.',
  ];
  for (final (i, w) in words.indexed) {
    s.entry('sample$i')?.text = w;
  }
  for (final (i, (ago, text, people, x, y, sky, temp, place, big)) in _days.indexed) {
    final d = DateTime(today.year, today.month, today.day - ago);
    s.putEntry(
      Entry(
        id: 'mock$i',
        date: FuzzyDate.of(d),
        minute: 8 * 60 + i * 97 % (14 * 60),
        written: d.add(const Duration(hours: 21)),
        text: text,
        people: [for (final p in people) who[p]!],
        feeling: Feeling(x, y),
        weather: sky == null ? null : EntryWeather(tempC: temp.toDouble(), condition: sky),
        place: place,
        big: big,
      ),
    );
  }
  s.settings
    ..['welcomed'] = true
    ..[valleyKey] = true;
  return s;
}

/// Days ago, the words, who was there, how it felt, the weather and its
/// temperature, where, and what stands there if it was a big day.
const _days = <(int, String, List<String>, double, double, String?, int, String?, Big?)>[
  (1, 'Leftovers for breakfast, a film for lunch. Nobody got dressed.', ['Imran', 'Sami'], .7, -.7, 'cloudy', 6, 'Home', null),
  (3, 'Everyone at ours for once. Eleven people, seven chairs.', ['Mum', 'Dad', 'Zara', 'Imran', 'Sami'], .9, .8, 'partly', 5, 'Home', null),
  (5, 'Snapped at Imran over nothing. Said sorry over the dishes.', ['Imran'], -.6, .4, 'rain', 7, 'Home', null),
  (6, 'Sami asked where the sun goes at night. I said Australia.', ['Sami'], .7, .1, 'clear', 4, null, null),
  (8, 'The boiler gave up. Three jumpers and soup.', ['Imran', 'Sami'], -.4, .3, 'snow', -1, 'Home', null),
  (11, 'First snow. Sami tried to put some in his pocket for later.', ['Sami', 'Imran'], .9, .8, 'snow', 0, 'The park', null),
  (13, 'Presentation went badly. Forgot the one number that mattered.', [], -.8, .7, 'storm', 8, 'Work', null),
  (15, 'Quiet Sunday. Bread, radio, nothing else.', [], .6, -.8, 'cloudy', 7, 'Home', null),
  (18, 'Long call with Zara. She might move back.', ['Zara'], .6, .4, null, 0, null, null),
  (21, 'Couldn’t sleep. Listened to the storm until four.', [], -.6, .5, 'storm', 9, 'Home', null),
  (26, 'Dad fixed the shelf and told me how he fixed the shelf.', ['Dad'], .6, .2, 'cloudy', 8, 'Home', null),
  (31, 'Fever gone. He asked for toast at six in the morning.', ['Sami'], .5, -.4, 'fog', 6, 'Home', null),
  (33, 'Sami has a fever. We took turns sitting up.', ['Sami', 'Imran'], -.7, .5, 'rain', 9, 'Home', null),
  (37, 'Missed Nani today, for no reason I could find.', ['Nani'], -.6, -.7, 'cloudy', 9, null, null),
  (41, 'Walked to work through the leaves. Late, didn’t care.', [], .7, -.2, 'partly', 11, null, null),
  (53, 'Bonfire night. Sami hid inside my coat and loved it.', ['Sami', 'Imran', 'Zara'], .8, .7, 'clear', 7, 'The park', null),
  (60, 'Mum turned up with food and didn’t ask any questions.', ['Mum'], .4, -.6, 'rain', 12, 'Home', null),
  (61, 'Got told the project is cancelled. A year of work.', [], -.9, .3, 'rain', 11, 'Work', null),
  (66, 'New project. Smaller, and mine.', [], .8, .5, 'clear', 14, 'Work', null),
  (74, 'Apple picking. We have forty apples and no plan.', ['Imran', 'Sami'], .8, .5, 'partly', 15, 'The orchard', null),
  (92, 'Sami’s third birthday. A digger cake, mostly on the floor.', ['Sami', 'Imran', 'Mum', 'Dad', 'Zara'], .9, .9, 'clear', 19, 'Home', null),
  (101, 'First day of nursery. He didn’t look back. I did.', ['Sami'], .1, .4, 'partly', 18, null, null),
  (116, 'Handed back the keys to the old place. It echoed.', ['Imran'], -.2, -.6, 'cloudy', 21, null, null),
  (142, 'Sat on the harbour wall eating chips. Perfect hour.', ['Imran', 'Sami'], .9, -.3, 'clear', 25, 'The sea', null),
  (150, 'Too hot to think. Argued about the fan.', ['Imran'], -.5, .7, 'clear', 33, 'Home', null),
  (160, 'Swam before anyone was up. The water was glass.', [], .8, -.6, 'clear', 22, 'The sea', null),
  (174, 'It’s nothing. Dad’s fine. Cried in the car park.', ['Dad', 'Mum'], .7, .6, 'rain', 18, 'Hospital', null),
  (177, 'Dad’s hospital scan. Waiting is the worst part.', ['Dad', 'Mum'], -.8, .6, 'cloudy', 19, 'Hospital', null),
  (188, 'Picnic, wasps, ran. Still a good day.', ['Zara', 'Sami'], .7, .6, 'partly', 23, 'The park', null),
  (199, 'Five years married. Same restaurant, same table, still raining.', ['Imran'], .9, .4, 'rain', 16, null, null),
  (222, 'Sami planted a bean and checks it every ten minutes.', ['Sami'], .8, .2, 'clear', 17, 'Home', null),
  (236, 'Wrote nothing for weeks. Today the kitchen smelled like Nani’s.', ['Nani'], .3, -.7, null, 0, 'Home', null),
  (251, 'Flat hunting, day nine. Everything is a cupboard.', ['Imran'], -.5, .2, 'rain', 10, null, null),
  (268, 'Zara and I drove to the coast just to look at it.', ['Zara'], .9, .3, 'partly', 12, 'The sea', null),
  (287, 'Turned thirty. Felt exactly like twenty-nine with cake.', ['Imran', 'Sami', 'Zara'], .8, .6, 'clear', 11, 'Home', null),
  (315, 'Grey week. Everyone has a cold and an opinion.', ['Imran', 'Sami'], -.6, -.3, 'cloudy', 5, 'Home', null),
  (334, 'Snowed in. Made a fort and lived there until bedtime.', ['Sami', 'Imran'], .9, .6, 'snow', -3, 'Home', null),
  (347, 'Slipped on the ice in front of the whole bus stop.', [], -.4, .6, 'snow', -2, null, null),
  (365, 'Power cut. The four of us round one candle.', ['Mum', 'Dad', 'Imran'], .7, -.4, 'storm', 6, 'Home', null),
  (398, 'Sami said “no” forty times. I counted.', ['Sami'], -.2, .6, 'cloudy', 8, 'Home', null),
  (431, 'Ran five kilometres without stopping. Told everyone.', [], .9, .9, 'clear', 13, 'The park', null),
  (470, 'Back to work after the long summer. It smelled the same.', [], -.3, -.2, 'partly', 17, 'Work', null),
  (512, 'A week in the hills with no signal. Read four books.', ['Imran', 'Sami'], .8, -.8, 'partly', 20, 'The hills', null),
  (540, 'Thunder over the lake. We counted the seconds out loud.', ['Imran', 'Sami'], .6, .7, 'storm', 21, 'The hills', null),
  (588, 'Zara failed the exam. We ate ice cream and hated the exam.', ['Zara'], -.4, -.4, 'cloudy', 15, null, null),
  (644, 'Finally finished the blanket I began when Sami was born.', ['Sami'], .8, -.5, null, 0, 'Home', null),
  (702, 'Woke to white. Whole street out before breakfast.', ['Imran', 'Sami'], .9, .7, 'snow', -4, null, null),
  (731, 'Still can’t cook rice. Mum laughed down the phone.', ['Mum'], .3, .1, 'rain', 8, 'Home', null),
  (790, 'Sami’s first word was “more”. Naturally.', ['Sami', 'Imran'], .9, .7, 'partly', 12, 'Home', null),
  (840, 'So tired I put the keys in the fridge.', ['Sami'], -.6, -.8, 'cloudy', 16, 'Home', null),
  (905, 'First holiday with a baby. Packed the whole house.', ['Imran', 'Sami'], .5, .7, 'clear', 27, 'The sea', null),
  (1010, 'Four in the morning, both of us awake, him laughing.', ['Sami'], .4, -.3, 'rain', 6, 'Home', null),
  (1105, 'Hard month. I don’t want to write it down, only that it was.', [], -.8, -.7, 'fog', 7, null, null),
  (1290, 'The baby kicked during the film. At the good part.', ['Imran'], .9, .5, 'clear', 23, null, null),
  (1385, 'Two lines on the test. We sat on the bathroom floor.', ['Imran'], .8, .9, 'fog', 3, 'Home', null),
  (1470, 'Quit the job. Hands shaking all the way home.', [], -.2, .9, 'storm', 12, 'Work', Big.tower),
  (1560, 'Dad taught Imran to fish. Neither caught anything.', ['Dad', 'Imran'], .7, -.5, 'partly', 20, 'The lake', null),
  (1690, 'Zara moved out of Mum’s. Mum rearranged her room by five.', ['Zara', 'Mum'], .1, -.3, 'rain', 11, null, null),
  (1823, 'New Year’s Eve on a roof with cold hands and good people.', ['Imran', 'Zara'], .9, .9, 'clear', 1, null, null),
  (2120, 'Lockdown walk. Waved at a stranger. She waved back.', ['Imran'], .2, -.5, 'partly', 14, 'The park', null),
  (2240, 'Everyone on one screen, all talking at once.', ['Mum', 'Dad', 'Zara'], .3, .3, 'cloudy', 10, 'Home', null),
  (2390, 'Moved in with Imran. Two kettles now.', ['Imran'], .9, .5, 'partly', 18, 'Home', null),
  (2560, 'Hiked up in cloud, saw nothing, ate well.', ['Imran', 'Zara'], .6, .2, 'fog', 9, 'The hills', null),
  (2690, 'Met Imran’s mother. I spilled the tea.', ['Imran'], .1, .8, 'rain', 13, null, null),
  (2870, 'The house feels wrong without Nani’s radio.', ['Mum'], -.8, -.6, 'rain', 6, 'Mum’s', null),
];
