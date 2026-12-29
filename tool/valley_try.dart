// The valley over the made-up family's diary, to look at and walk around in.
// Nothing is saved. Build it under another application id, away from a real
// diary:
//
//   flutter build apk --release --target-platform android-arm64 -t tool/valley_try.dart
//
// A light can be picked with --dart-define=LIGHT=day, dusk or night, and one
// weather for every memory with --dart-define=SKY=storm, snow, rain or fog. Or
// without building again: `adb push` a file called "try" into the app's own
// files folder, with the light and then the weather in it ("dusk storm"), or
// "intro" for the introduction.
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:me_diary/diary/model.dart';
import 'package:me_diary/diary/store.dart';
import 'package:me_diary/diary/theme.dart';
import 'package:me_diary/diary/valley/on.dart';
import 'package:me_diary/diary/valley/valley_intro.dart';
import 'package:me_diary/diary/valley/valley_page.dart';
import 'package:path_provider/path_provider.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await ValleyGate.start();
  var light = const String.fromEnvironment('LIGHT'), sky = const String.fromEnvironment('SKY');
  final asked = File('${(await getExternalStorageDirectory())?.path}/try');
  if (asked.existsSync()) {
    final words = asked.readAsStringSync().trim().split(' ');
    light = words.first;
    sky = words.elementAtOrNull(1) ?? '';
  }
  final store = sampleValley();
  if (light != '' && light != 'intro') store.settings[valleyLightKey] = light;
  if (sky != '') {
    for (final e in store.entries) {
      e.weather = EntryWeather(tempC: 0, condition: sky);
    }
  }
  runApp(
    DiaryScope(
      store: store,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: diaryTheme(),
        onGenerateRoute: (_) => diaryRoute((_) => light == 'intro' ? const ValleyIntro() : const ValleyPage(), name: '/diary'),
      ),
    ),
  );
}
