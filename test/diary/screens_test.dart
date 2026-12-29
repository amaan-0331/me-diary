// Renders every diary screen with the sample family, as a smoke test. With
// SHOTS=<dir> set, it also saves each screen as a PNG there:
//   SHOTS=/tmp/shots flutter test test/diary/screens_test.dart
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:me_diary/diary/ai/ai.dart';
import 'package:me_diary/diary/ai/feelings.dart';
import 'package:me_diary/diary/backup.dart';
import 'package:me_diary/diary/diary_shell.dart';
import 'package:me_diary/diary/entry_page.dart';
import 'package:me_diary/diary/lines/add_connection_page.dart';
import 'package:me_diary/diary/lines/edit_person_page.dart';
import 'package:me_diary/diary/lines/people_page.dart';
import 'package:me_diary/diary/model.dart';
import 'package:me_diary/diary/person_page.dart';
import 'package:me_diary/diary/settings_page.dart';
import 'package:me_diary/diary/store.dart';
import 'package:me_diary/diary/widgets.dart';
import 'package:me_diary/diary/write_page.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'sample.dart';

Future<void> _fonts() async {
  Future<void> load(String family, List<String> files) async {
    final l = FontLoader(family);
    for (final f in files) {
      l.addFont(rootBundle.load(f));
    }
    await l.load();
  }

  await load('Inter', ['assets/fonts/Inter-Regular.ttf', 'assets/fonts/Inter-Medium.ttf', 'assets/fonts/Inter-SemiBold.ttf']);
  await load('Literata', ['assets/fonts/Literata-Regular.ttf', 'assets/fonts/Literata-Medium.ttf', 'assets/fonts/Literata-Italic.ttf']);
  await load('packages/fluentui_system_icons/FluentSystemIcons-Regular', ['packages/fluentui_system_icons/fonts/FluentSystemIcons-Regular.ttf']);
  await load('packages/fluentui_system_icons/FluentSystemIcons-Filled', ['packages/fluentui_system_icons/fonts/FluentSystemIcons-Filled.ttf']);
}

final _shots = Platform.environment['SHOTS'];
final _key = GlobalKey();

Future<void> _shot(WidgetTester t, String name) async {
  if (_shots == null) return;
  await t.runAsync(() async {
    final b = _key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final img = await b.toImage(pixelRatio: 2);
    final png = await img.toByteData(format: ui.ImageByteFormat.png);
    Directory(_shots!).createSync(recursive: true);
    File('$_shots/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
  });
}

void main() {
  late DiaryStore store;
  final nav = GlobalKey<NavigatorState>();

  setUpAll(_fonts);

  Future<void> app(WidgetTester t) async {
    t.view.physicalSize = const Size(390 * 3, 844 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    store = (await t.runAsync(sampleStore))!;
    await t.pumpWidget(RepaintBoundary(
      key: _key,
      child: DiaryScope(
        store: store,
        child: MaterialApp(navigatorKey: nav, debugShowCheckedModeBanner: false, home: const SizedBox()),
      ),
    ));
    nav.currentState!.push(DiaryShell.route());
    await t.pumpAndSettle();
  }

  Future<void> open(WidgetTester t, Route<void> r, {Duration settle = const Duration(milliseconds: 600)}) async {
    nav.currentState!.push(r);
    await t.pump();
    await t.pump(settle);
  }

  String id(String name) => store.people.firstWhere((p) => p.name == name).id;

  testWidgets('on this day: not this one, undo, and having it back', (t) async {
    await app(t);
    final e = store.onThisDay(DateTime.now()).single, who = store.person(e.people.first)!;
    Future<void> ask(String choice) async {
      await t.tap(find.byTooltip('Don’t bring this up'));
      await t.pumpAndSettle();
      expect(find.text('Don’t bring this up?'), findsOneWidget);
      if (choice == 'Not this memory') await _shot(t, '01b-hush');
      await t.tap(find.text(choice));
      await t.pumpAndSettle();
      expect(find.textContaining('ON THIS DAY'), findsNothing);
    }

    await ask('Not this memory');
    await t.tap(find.text('Undo'));
    await t.pumpAndSettle();
    expect(find.textContaining('ON THIS DAY'), findsOneWidget);

    await ask('No memories with ${who.called}');
    // The way back leaves by itself, and gives the buttons under it back.
    expect(find.text('Undo'), findsOneWidget);
    await t.pump(const Duration(seconds: 7));
    await t.pumpAndSettle();
    expect(find.text('Undo'), findsNothing);
    await open(t, SettingsPage.route());
    await t.scrollUntilVisible(find.text('Not brought up'), 200, scrollable: find.byType(Scrollable).first);
    await t.pumpAndSettle();
    expect(find.text('Anything with ${who.called}'), findsOneWidget);
    await t.tap(find.text('Not brought up'));
    await t.pumpAndSettle();
    await _shot(t, '01c-hushed');
    await t.tap(find.text('Bring back'));
    await t.pumpAndSettle();
    expect(store.onThisDay(DateTime.now()), [e]);
  });

  testWidgets('diary screens', (t) async {
    await app(t);
    expect(find.text('What stayed with you today?'), findsOneWidget);
    expect(find.textContaining('ON THIS DAY'), findsOneWidget);
    await _shot(t, '01-today');

    await open(t, WritePage.route(entryId: store.entries.first.id));
    await _shot(t, '02-write');
    nav.currentState!.pop();
    await t.pumpAndSettle();

    await open(t, WritePage.route(start: WriteStart.memory));
    await t.pumpAndSettle();
    expect(find.text('When did this happen?'), findsOneWidget);
    await _shot(t, '03-when');
    await t.tap(find.text('Set date'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).first, 'The summer Imran and I drove to the coast.');
    await t.pump(const Duration(seconds: 1));
    await _shot(t, '03b-write-memory');
    await t.tap(find.text('Done'));
    await t.pumpAndSettle();
    expect(store.entries.any((e) => e.text.startsWith('The summer Imran')), isTrue);
    nav.currentState!.pop();
    await t.pumpAndSettle();

    await open(t, EntryPage.route(store.entries.first.id));
    await _shot(t, '04-entry');
    nav.currentState!.pop();
    await t.pumpAndSettle();

    await t.tap(find.text('Browse').last);
    await t.pumpAndSettle();
    final now = DateTime.now();
    expect(find.text('ON ${now.day} ${monthName(now.month).toUpperCase()}'), findsOneWidget);
    await _shot(t, '07-browse');
    await t.enterText(find.byType(TextField).first, 'zara');
    await t.pumpAndSettle();
    expect(find.text('2 entries'), findsOneWidget);
    await _shot(t, '07b-search');
    await t.enterText(find.byType(TextField).first, '');
    await t.tap(find.text('Feelings'));
    await t.pumpAndSettle();
    await _shot(t, '07c-feelings');
    await t.tap(find.text('At ease'));
    await t.pumpAndSettle();
    expect(find.text('2 entries'), findsOneWidget);
    await _shot(t, '07d-at-ease');
    await t.tap(find.text('At ease'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).first, '');
    await t.pumpAndSettle();

    await t.tap(find.text('Life').last);
    await t.pump();
    DiaryScope.nav(nav.currentContext!).go(1, linesAt: 2014.55);
    for (var i = 0; i < 30; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    await _shot(t, '05-lines-2014');
    DiaryScope.nav(nav.currentContext!).go(1, linesAt: 2024.6);
    for (var i = 0; i < 30; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    await _shot(t, '05b-lines-2024');

    await open(t, PersonPage.route(id('Nana')));
    expect(find.text('Write about Nana'), findsOneWidget);
    await _shot(t, '06-person');
    nav.currentState!.pop();
    await t.pump(const Duration(milliseconds: 600));

    // A partner counts from when you met, not from when they were born.
    await open(t, PersonPage.route(id('Layla')));
    expect(find.text('Your partner · since 2023'), findsOneWidget);
    await _shot(t, '06b-partner');
    nav.currentState!.pop();
    await t.pump(const Duration(milliseconds: 600));

    // Your own page is everything you've written, not entries tagged "you".
    await open(t, PersonPage.route(store.you.id));
    expect(find.text('${store.entries.length}'), findsOneWidget);
    nav.currentState!.pop();
    await t.pump(const Duration(milliseconds: 600));

    await open(t, PeoplePage.route());
    expect(find.text('FAMILY · 6'), findsOneWidget);
    await _shot(t, '08-people');

    await open(t, EditPersonPage.route(id('Mom')));
    expect(find.text('What you call them'), findsOneWidget);
    await _shot(t, '09-edit');
    await t.scrollUntilVisible(find.text('Partner of Dad'), 200, scrollable: find.ancestor(of: find.text('Colour'), matching: find.byType(Scrollable)).first);
    expect(find.text('Partner of Dad'), findsOneWidget);

    await open(t, AddConnectionPage.route(id('Mom')));
    await t.tap(find.text('Grandpa'));
    await t.pump(const Duration(milliseconds: 900));
    await _shot(t, '10a-add-who');
    await t.tap(find.text('Next'));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Mom is Grandpa’s…'), findsOneWidget);
    await t.tap(find.text('Child'));
    await t.pump(const Duration(milliseconds: 900));
    await _shot(t, '10b-add-rel');
    await t.tap(find.text('Next'));
    await t.pump(const Duration(milliseconds: 900));
    expect(find.text('when Mom was born'), findsOneWidget);
    expect(find.text('Mom’s line will branch from Grandpa’s'), findsOneWidget);
    await _shot(t, '10c-add-when');
    await t.tap(find.text('Add connection'));
    await t.pump(const Duration(milliseconds: 600));
    expect(store.connections.where((c) => c.a == id('Grandpa') && c.b == id('Mom')), hasLength(1));

    // A new sibling: one sheet makes them a child of both your parents.
    await open(t, AddConnectionPage.route(store.you.id));
    expect(find.text('ALREADY FAMILY THROUGH OTHERS'), findsOneWidget, reason: 'grandparents aren’t "not yet connected"');
    await t.enterText(find.byType(TextField).first, 'Zain');
    await t.pump();
    await t.tap(find.text('Someone new: Zain'));
    await t.pump();
    await t.tap(find.text('Next'));
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.text('Sibling'));
    await t.pump();
    await t.tap(find.text('Next'));
    await t.pump(const Duration(milliseconds: 900));
    expect(find.text('When was Zain born?'), findsOneWidget);
    expect(find.text('You and Zain, siblings'), findsOneWidget);
    expect(find.text('Through Mom and Dad'), findsOneWidget);
    expect(find.text('Zain is Mom’s child too'), findsOneWidget);
    expect(find.text('Zain is Dad’s child too'), findsOneWidget);
    await _shot(t, '10d-add-sibling');
    await t.tap(find.text('Add 2 connections'));
    await t.pump(const Duration(milliseconds: 600));
    expect(store.parentsOf(id('Zain')), unorderedEquals([id('Mom'), id('Dad')]));
    expect(store.connections.where((c) => c.kind == Kind.sibling), isEmpty);
    expect(store.relationToYou(id('Zain')), 'Your sibling');

    nav.currentState!.popUntil((r) => r.settings.name == DiaryShell.routeName);
    await t.pump(const Duration(milliseconds: 600));
    await open(t, SettingsPage.route());
    expect(find.text('Back up to Google Drive'), findsOneWidget);
    await _shot(t, '11-settings');

    // Backing up to Drive, as Android reports it.
    final channel = const MethodChannel('me/backup');
    // Earlier today, even just after midnight.
    final midnight = DateTime(now.year, now.month, now.day);
    DateTime ago(Duration d) => now.subtract(d).isBefore(midnight) ? midnight : now.subtract(d);
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async => switch (call.method) {
          'status' => {
              'enabled': true,
              'account': 'someone@gmail.com',
              'lastAt': ago(const Duration(hours: 2)).millisecondsSinceEpoch,
              'size': 13 * 1024 * 1024,
              'frequency': 'daily',
              'cellular': false,
              'localOn': true,
              'localWhere': 'Documents/Me/Me diary backup.zip',
              'localAt': ago(const Duration(minutes: 5)).millisecondsSinceEpoch,
              'localSize': 12 * 1024 * 1024,
            },
          _ => null,
        });
    await t.runAsync(Backup.refresh);
    await t.pump();
    // Past the choice of 2D or 3D.
    await t.drag(find.byType(ListView), const Offset(0, -330));
    await t.pump(const Duration(milliseconds: 600));
    expect(find.text('someone@gmail.com'), findsOneWidget);
    expect(find.textContaining('Last backup today at'), findsOneWidget);
    expect(find.text('Daily'), findsOneWidget);
    expect(find.text('Backups wait for Wi-Fi'), findsOneWidget);
    expect(find.text('Documents/Me/Me diary backup.zip'), findsOneWidget);
    expect(find.textContaining('It stays even if Me is uninstalled'), findsOneWidget);
    await _shot(t, '11b-settings-drive');
    await t.tap(find.text('Daily'));
    await t.pump(const Duration(milliseconds: 600));
    expect(find.text('After I write'), findsOneWidget);
    await _shot(t, '11c-backup-frequency');
    nav.currentState!.pop();
    await t.pump(const Duration(milliseconds: 600));
    await t.drag(find.byType(ListView), const Offset(0, -700));
    await t.pump(const Duration(milliseconds: 600));
    expect(find.text('Restore from this phone'), findsOneWidget);
    await _shot(t, '11d-settings-restore');
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    Backup.status.value = const BackupStatus();
    nav.currentState!.pop();
    await t.pump(const Duration(milliseconds: 600));
  });

  testWidgets('sheets, menus and dialogs', (t) async {
    await app(t);
    Future<void> close() async {
      nav.currentState!.pop();
      await t.pump();
      await t.pump(const Duration(milliseconds: 600));
    }

    Future<void> tapIcon(IconData icon) async {
      await t.tap(find.byIcon(icon).first);
      await t.pump();
      await t.pump(const Duration(milliseconds: 600));
    }

    await open(t, WritePage.route(entryId: store.entries.first.id));
    await tapIcon(FluentIcons.person_add_24_regular);
    await _shot(t, '20-people-sheet');
    await close();
    await tapIcon(FluentIcons.emoji_24_regular);
    await _shot(t, '21-feeling-sheet');
    await close();
    await tapIcon(FluentIcons.location_24_regular);
    await _shot(t, '22-place-sheet');
    await close();
    await tapIcon(FluentIcons.camera_24_regular);
    await _shot(t, '23-photo-sheet');
    await close();
    await t.tap(find.textContaining('Today,'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 600));
    await _shot(t, '24-when-day');
    await t.tap(find.text('Month').first);
    await t.pump(const Duration(milliseconds: 300));
    await _shot(t, '25-when-month');
    await t.tap(find.text('Around').last);
    await t.pump(const Duration(milliseconds: 300));
    await _shot(t, '26-when-around');
    await close();
    await close();

    await open(t, EntryPage.route(store.entries.first.id));
    await tapIcon(FluentIcons.more_horizontal_24_regular);
    await _shot(t, '27-entry-menu');
    await close();
    await close();

    await open(t, EditPersonPage.route(id('Mom')));
    await t.tap(find.text('Still here'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 600));
    await _shot(t, '28-left-sheet');
    await close();
    await t.scrollUntilVisible(find.text('Partner of Dad'), 200, scrollable: find.ancestor(of: find.text('Colour'), matching: find.byType(Scrollable)).first);
    await t.tap(find.text('Partner of Dad'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 600));
    await _shot(t, '29-connection-menu');
    await close();
    await t.drag(find.text('Partner of Dad'), const Offset(0, -600));
    await t.pump(const Duration(milliseconds: 600));
    await t.tap(find.text('Remove Mom'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 600));
    await _shot(t, '30-confirm');
    await close();
    await close();

    // From your own page, the connection reads "Layla & you".
    await open(t, EditPersonPage.route(store.you.id));
    await t.scrollUntilVisible(find.text('Partner of Layla'), 200, scrollable: find.ancestor(of: find.text('Colour'), matching: find.byType(Scrollable)).first);
    await t.tap(find.text('Partner of Layla'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 600));
    expect(find.text('Layla & you'), findsOneWidget);
    await close();
    await close();

    await open(t, PersonPage.route(store.people.firstWhere((p) => p.isYou).id));
    await _shot(t, '31-person-you');
    await close();
    await open(t, PersonPage.route(id('Sam')));
    await _shot(t, '32-person-sam');
    await close();
  });

  testWidgets('the words suggest who and when; a tap adds them', (t) async {
    await app(t);
    await open(t, WritePage.route());
    await t.enterText(find.byType(TextField).first, 'Yesterday my sister and Zara came over. Mum sent biryani.');
    await t.pump(const Duration(milliseconds: 400));
    await t.pump(const Duration(milliseconds: 300));
    await _shot(t, '21c-suggestions');
    expect(find.text('Aisha'), findsOneWidget);
    expect(find.text('Zara'), findsOneWidget);
    // Mum is further along.
    await t.drag(find.text('Zara'), const Offset(-300, 0));
    await t.pump();
    expect(find.text('Mom'), findsOneWidget);
    expect(find.text('Dad'), findsNothing, reason: 'Mum is Mom, not Dad');
    await t.drag(find.text('Mom'), const Offset(300, 0));
    await t.pump();
    expect(find.byIcon(FluentIcons.calendar_ltr_20_regular), findsOneWidget);

    // A tap puts them on the entry, and the suggestion goes.
    await t.tap(find.text('Aisha'));
    await t.tap(find.byIcon(FluentIcons.calendar_ltr_20_regular));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.byIcon(FluentIcons.calendar_ltr_20_regular), findsNothing);
    expect(find.widgetWithText(PersonChip, 'Aisha'), findsOneWidget);
    expect(find.widgetWithText(Pill, 'Yesterday'), findsOneWidget, reason: 'the date at the top');
    await _shot(t, '21d-suggestions-taken');

    // Not now: the rest go, and stay gone while you write.
    await t.tap(find.byIcon(FluentIcons.dismiss_16_regular));
    await t.pump(const Duration(milliseconds: 300));
    await t.enterText(find.byType(TextField).first, 'Yesterday my sister and Zara came over. Mum sent biryani. Lovely.');
    await t.pump(const Duration(milliseconds: 700));
    expect(find.text('Zara'), findsNothing);
    nav.currentState!.pop();
    await t.pumpAndSettle();
    final e = store.entries.firstWhere((e) => e.text.endsWith('Lovely.'));
    expect(e.people, [id('Aisha')]);
    expect(e.date, FuzzyDate.of(DateTime.now().subtract(const Duration(days: 1))));
  });

  /// AI on this phone, with the model "downloaded" (a stand-in for the
  /// native side: token counts for vectors) when [on].
  Future<void> ai(WidgetTester t, {bool? on}) async {
    final dir = Directory.systemTemp.createTempSync('ai');
    addTearDown(() {
      Ai.reset();
      dir.deleteSync(recursive: true);
    });
    final vocab = File('test/fixtures/ai/e5-small-vocab.txt');
    Ai.files = [ModelFile('model.tflite', '', 10, ''), ModelFile('vocab.txt', '', vocab.lengthSync(), '')];
    if (on != null) File('${dir.path}/state.json').writeAsStringSync('{"on":$on}');
    if (on == true) {
      Directory('${dir.path}/feelings-1').createSync();
      File('${dir.path}/feelings-1/model.tflite').writeAsBytesSync(List.filled(10, 0));
      vocab.copySync('${dir.path}/feelings-1/vocab.txt');
    }
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('me/ai'), (call) async {
      if (call.method == 'supported') return true;
      if (call.method != 'embed') return null;
      return [
        for (final ids in (call.arguments as Map)['ids'] as List)
          () {
            final v = Float32List(384);
            for (final id in ids as Int32List) {
              v[id % 384] += 1;
            }
            final n = sqrt(v.fold(0.0, (a, x) => a + x * x));
            return Float32List.fromList([for (final x in v) x / n]);
          }(),
      ];
    });
    await t.runAsync(() async {
      await Ai.init(dir: dir, download: false);
      if (on == true) await Feelings.get();
    });
  }

  testWidgets('AI: the banner, turning it on, and Settings', (t) async {
    await ai(t);
    await app(t);
    expect(find.text('AI, only on your phone'), findsOneWidget);
    await _shot(t, '40-ai-banner');

    await t.tap(find.text('Take a look'));
    await t.pumpAndSettle();
    expect(find.text('Runs on this phone'), findsOneWidget);
    await _shot(t, '41-ai-hello');
    await t.tap(find.text('Turn on'));
    await t.pumpAndSettle();
    expect(find.textContaining('Download · '), findsOneWidget);
    await _shot(t, '42-ai-feelings');

    // Back is the first step again, and nothing was turned on.
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('Runs on this phone'), findsOneWidget);
    expect(Ai.instance.on, isNull);
    await t.tap(find.text('Turn on'));
    await t.pumpAndSettle();

    // The download itself is tested in ai_test.dart; here it shows going.
    await t.tap(find.textContaining('Download · '));
    await t.pump();
    expect(Ai.instance.on, isTrue);
    Ai.instance
      ..state = ModelState.downloading
      ..progress = .42
      ..notifyListeners();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('42%'), findsOneWidget);
    expect(find.text('Talk it through'), findsOneWidget);
    await _shot(t, '43-ai-downloading');
    Ai.instance
      ..state = ModelState.ready
      ..notifyListeners();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Ready'), findsOneWidget);
    await _shot(t, '44-ai-ready');
    await t.tap(find.text('Done'));
    await t.pumpAndSettle();
    expect(find.text('AI, only on your phone'), findsNothing);

    await open(t, SettingsPage.route());
    await t.scrollUntilVisible(find.text('Feeling suggestions'), 300);
    await t.pumpAndSettle();
    expect(find.textContaining('On · uses'), findsOneWidget);
    await _shot(t, '45-ai-settings');
    await t.tap(find.text('Feeling suggestions'));
    await t.pumpAndSettle();
    expect(Ai.instance.on, isFalse);
    expect(find.text('Off'), findsOneWidget);
  });

  testWidgets('AI: the banner closes for good', (t) async {
    await ai(t);
    await app(t);
    await t.tap(find.bySemanticsLabel('Hide'));
    await t.pumpAndSettle();
    expect(find.text('AI, only on your phone'), findsNothing);
    expect(Ai.instance.showBanner, isFalse);
  });

  testWidgets('AI: feelings are suggested as you write; a tap adds one', (t) async {
    await ai(t, on: true);
    await app(t);
    await open(t, WritePage.route());
    await t.enterText(find.byType(TextField).first, 'So proud of what I achieved');
    await t.pump(const Duration(milliseconds: 900));
    // The model's answer comes over a channel, which needs real time.
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('Proud'), findsOneWidget);
    await _shot(t, '46-ai-feeling-suggested');
    await t.tap(find.text('Proud'));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.widgetWithText(InfoChip, 'Proud'), findsOneWidget);
    await _shot(t, '47-ai-feeling-added');
    nav.currentState!.pop();
    await t.pumpAndSettle();
    expect(store.entries.firstWhere((e) => e.text.startsWith('So proud')).feeling!.words, ['Proud']);
  });

  testWidgets('the feeling sheet: start from a word, add your own', (t) async {
    await app(t);
    await open(t, WritePage.route());
    await t.tap(find.byIcon(FluentIcons.emoji_24_regular).first);
    await t.pump();
    await t.pump(const Duration(milliseconds: 600));
    expect(find.text('Touch where it sits'), findsOneWidget);
    await _shot(t, '21b-feeling-empty');

    // A word picked first puts the dot where it sits.
    await t.tap(find.text('Calm'));
    await t.pump();
    expect(find.text('Touch where it sits'), findsNothing);
    expect(find.text('Fairly light, very low energy'), findsOneWidget);
    await t.ensureVisible(find.text('Other words…'));
    await t.tap(find.text('Other words…'));
    await t.pump();
    await t.enterText(find.byType(TextField).last, 'wistful');
    await t.pump();
    await t.ensureVisible(find.text('Add “Wistful”'));
    await t.tap(find.text('Add “Wistful”'));
    await t.pump();
    expect(find.text('2 of 3'), findsOneWidget);
    await _shot(t, '21c-feeling-words');
    await t.tap(find.text('Done').last);
    await t.pump();
    await t.pump(const Duration(milliseconds: 600));
    expect(find.text('Calm, Wistful'), findsOneWidget);
  });

  testWidgets('a new diary starts empty and asks for your people', (t) async {
    t.view.physicalSize = const Size(390 * 3, 844 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final empty = DiaryStore(Directory.systemTemp.createTempSync('diary'));
    await t.runAsync(empty.load);
    // Past the welcome (first_run_test goes through it).
    empty.settings['welcomed'] = true;
    store = empty;
    await t.pumpWidget(RepaintBoundary(
      key: _key,
      child: DiaryScope(store: empty, child: MaterialApp(navigatorKey: nav, home: const SizedBox())),
    ));
    nav.currentState!.push(DiaryShell.route());
    await t.pumpAndSettle();
    expect(find.textContaining('Your diary is empty'), findsOneWidget);
    await _shot(t, '00-empty-today');
    await t.tap(find.text('Life').last);
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('Your life, as lines'), findsOneWidget);
    await _shot(t, '00-empty-lines');
    await t.tap(find.text('Add someone'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 600));
    await t.enterText(find.byType(TextField).first, 'Mom');
    await t.pump(const Duration(milliseconds: 200));
    expect(empty.people.where((p) => p.name == 'Mom'), isEmpty, reason: 'saved after a pause, not on every key');
    await t.pump(const Duration(milliseconds: 300));
    expect(empty.people.where((p) => p.name == 'Mom'), hasLength(1));
    nav.currentState!.pop();
    await t.pump(const Duration(milliseconds: 600));
  });

  testWidgets('an assistant’s reply fills in your lines', (t) async {
    t.view.physicalSize = const Size(390 * 3, 844 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final empty = DiaryStore(Directory.systemTemp.createTempSync('diary'));
    await t.runAsync(empty.load);
    // Past the welcome (first_run_test goes through it).
    empty.settings['welcomed'] = true;
    store = empty;
    String? copied;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
      return null;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await t.pumpWidget(RepaintBoundary(
      key: _key,
      child: DiaryScope(store: empty, child: MaterialApp(navigatorKey: nav, home: const SizedBox())),
    ));
    nav.currentState!.push(DiaryShell.route());
    await t.pumpAndSettle();
    await t.tap(find.text('Life').last);
    await t.pump(const Duration(milliseconds: 500));
    await t.tap(find.text('Ask an assistant'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 600));
    expect(find.text('Let an assistant ask about your people'), findsOneWidget);

    await t.tap(find.text('Copy'));
    await t.pump();
    expect(copied, contains('Help me fill in my Life in the Me app'));
    expect(find.text('Copied'), findsOneWidget);
    await _shot(t, '14a-assistant');

    await t.enterText(find.byType(TextField), '''```json
{"you": {"born": 1994},
 "people": [{"id": "mum", "name": "Mum", "born": 1966}, {"id": "hana", "name": "Hana", "group": "friend", "met": 2006}],
 "connections": [{"kind": "parent", "a": "mum", "b": "you"}, {"kind": "friend", "a": "you", "b": "hana", "since": 2006}]}
```''');
    await t.pump(const Duration(milliseconds: 600));
    expect(find.text('Add 2 people'), findsOneWidget);
    await t.scrollUntilVisible(find.text('Family · born 1966'), 200, scrollable: find.ancestor(of: find.text('Pick an assistant'), matching: find.byType(Scrollable)).first);
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('NEW · 2'), findsOneWidget);
    expect(find.text('Friend · met 2006'), findsOneWidget);
    expect(empty.people, hasLength(1), reason: 'nothing changes before Add');
    await _shot(t, '14b-assistant-reply');

    await t.tap(find.text('Add 2 people'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 600));
    expect([for (final p in empty.people) p.name], ['You', 'Mum', 'Hana']);
    expect(empty.you.since, const FuzzyDate.year(1994));
    expect(empty.relationToYou(empty.people[1].id), 'Your parent');
    expect(find.text('Added 2 people, updated 1'), findsOneWidget);
    await t.pump(const Duration(seconds: 5));
  });
}
