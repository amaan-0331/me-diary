// The welcome, start to finish, and sharing people with family. With
// SHOTS=<dir> set, it saves each step as a PNG there:
//   SHOTS=/tmp/shots flutter test test/diary/first_run_test.dart
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:me_diary/diary/diary_shell.dart';
import 'package:me_diary/diary/first_run/people_step.dart';
import 'package:me_diary/diary/handoff.dart';
import 'package:me_diary/diary/lines/family_file.dart';
import 'package:me_diary/diary/lines/send_people_page.dart';
import 'package:me_diary/diary/model.dart';
import 'package:me_diary/diary/store.dart';

import 'sample.dart';

final _shots = Platform.environment['SHOTS'];
final _key = GlobalKey();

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

const _handoff = MethodChannel('me/handoff');

/// What Android would say on the "me/handoff" channel.
Future<void> _fromAndroid(WidgetTester t, String method) async {
  await t.binding.defaultBinaryMessenger.handlePlatformMessage(
    _handoff.name,
    const StandardMethodCodec().encodeMethodCall(MethodCall(method)),
    (_) {},
  );
}

Future<void> _settle(WidgetTester t, [int ms = 600]) async {
  await t.pump();
  await t.pump(Duration(milliseconds: ms));
}

void main() {
  setUpAll(_fonts);

  late String? clip;
  late List<Map<Object?, Object?>> sent;
  late String? shared;

  setUp(() {
    clip = null;
    sent = [];
    shared = null;
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      switch (call.method) {
        case 'Clipboard.setData':
          clip = (call.arguments as Map)['text'] as String?;
        case 'Clipboard.getData':
          return clip == null ? null : {'text': clip};
      }
      return null;
    });
    m.setMockMethodCallHandler(_handoff, (call) async {
      switch (call.method) {
        case 'assistants':
          return ['com.openai.chatgpt', 'com.anthropic.claude', 'com.google.android.apps.bard'];
        case 'send':
          sent.add(call.arguments as Map);
          return true;
        case 'open':
          return true;
        case 'takeShared':
          final s = shared;
          shared = null;
          return s;
      }
      return null;
    });
  });

  Future<DiaryStore> open(WidgetTester t) async {
    t.view.physicalSize = const Size(390 * 3, 844 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final store = DiaryStore(Directory.systemTemp.createTempSync('diary'));
    await t.runAsync(store.load);
    final nav = GlobalKey<NavigatorState>();
    await t.pumpWidget(RepaintBoundary(
      key: _key,
      child: DiaryScope(store: store, child: MaterialApp(navigatorKey: nav, debugShowCheckedModeBanner: false, home: const SizedBox())),
    ));
    nav.currentState!.push(DiaryShell.route());
    await _settle(t);
    return store;
  }

  testWidgets('the welcome: you, your people with an assistant, a first entry', (t) async {
    final store = await open(t);

    // 1. A made-up family plays.
    expect(find.text('Your life, and the people in it'), findsOneWidget);
    await t.pump(const Duration(seconds: 3));
    await _shot(t, 'w1-welcome');
    await t.tap(find.text('Start yours'));
    await _settle(t);

    // 2. Family already on Me?
    expect(find.text('Does someone in your family already use Me?'), findsOneWidget);
    await _shot(t, 'w2-family');
    await t.tap(find.text('No, I’m the first'));
    await _settle(t);

    // 3. You.
    expect(find.text('What should Me call you?'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'Noor');
    await t.pump();
    await t.tap(find.text('Pick a year'));
    await _settle(t);
    await t.tap(find.text('Set'));
    await _settle(t);
    expect(find.textContaining('Everyone you add next appears beside you'), findsOneWidget);
    await _shot(t, 'w3-you');
    expect(store.you.name, 'You', reason: 'nothing saved before Next');
    await t.tap(find.text('Next'));
    await _settle(t);
    expect(store.you.name, 'Noor');
    expect(store.you.since?.year, DateTime.now().year - 30);

    // 4. Your people: Mum from a slot.
    expect(find.text('Who’s in your life?'), findsOneWidget);
    expect(find.text('ChatGPT'), findsOneWidget);
    expect(find.text('Claude'), findsOneWidget);
    await t.tap(find.text('Mum'));
    await _settle(t);
    await t.enterText(find.byType(TextField), 'Farah');
    await t.pump();
    await t.tap(find.text('Add'));
    await _settle(t);
    final farah = store.people.firstWhere((p) => p.name == 'Farah');
    expect(farah.nickname, 'Mum');
    expect(store.parentsOf(store.you.id), [farah.id]);
    await _shot(t, 'w4-people');

    // 5. With ChatGPT: the instructions go to it, and are copied too.
    await t.tap(find.text('ChatGPT'));
    await _settle(t);
    expect(sent.single['app'], 'com.openai.chatgpt');
    expect(sent.single['text'] as String, contains('Help me fill in my Life in the Me app'));
    expect(sent.single['text'] as String, contains('"name": "Farah"'), reason: 'it builds on who’s there');
    expect(sent.single['text'] as String, contains('I’m Noor, born ${DateTime.now().year - 30}. Don’t ask my name or birth again'));
    expect(clip, sent.single['text']);
    expect(find.text('Talk it through, then bring the list back'), findsOneWidget);
    expect(find.text('Open ChatGPT again'), findsOneWidget);
    await _shot(t, 'w5-assistant');

    // Coming back with the instructions still on the clipboard: nothing.
    await _fromAndroid(t, 'focus');
    await _settle(t);
    expect(find.text('Talk it through, then bring the list back'), findsOneWidget);

    // Coming back with its list copied: Me picks it up.
    clip = '''Here's your list for Me:

```json
{"me": "lines", "you": {"name": "Noor", "born": 1996},
 "people": [
  {"id": "${farah.id}", "name": "Farah", "nickname": "Mum", "group": "family", "born": 1968},
  {"id": "dad", "name": "Yusuf", "nickname": "Dad", "group": "family", "born": 1965},
  {"id": "zara", "name": "Zara", "group": "family", "born": 1999},
  {"id": "ali", "name": "Ali", "group": "friend", "met": 2010}
 ],
 "connections": [
  {"kind": "parent", "a": "dad", "b": "you"},
  {"kind": "partner", "a": "${farah.id}", "b": "dad", "since": 1992},
  {"kind": "parent", "a": "${farah.id}", "b": "zara"},
  {"kind": "parent", "a": "dad", "b": "zara"},
  {"kind": "friend", "a": "you", "b": "ali", "since": 2010}
 ]}
```''';
    await _fromAndroid(t, 'focus');
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await _settle(t);

    // 6. Check before adding.
    expect(find.text('Check before adding'), findsOneWidget);
    expect(find.textContaining('ChatGPT’s list on your clipboard'), findsOneWidget);
    expect(find.text('Add 3 people'), findsOneWidget);
    await _shot(t, 'w6-check');
    // Ali's wrong: untick him.
    await t.tap(find.text('Ali'));
    await t.pump();
    expect(find.text('Add 2 people'), findsOneWidget);
    await t.tap(find.text('Add 2 people'));
    await _settle(t);
    expect([for (final p in store.people) p.name], containsAll(['Yusuf', 'Zara']));
    expect(store.people.where((p) => p.name == 'Ali'), isEmpty);
    expect(store.you.since?.year, 1996);

    // Back on People with everyone, then the first entry.
    expect(find.text('Who’s in your life?'), findsOneWidget);
    await _shot(t, 'w4b-people-after');
    await t.tap(find.text('Next'));
    await _settle(t);

    // 7. First entry.
    expect(find.text('Now, about today'), findsOneWidget);
    expect(find.byTooltip('How did it feel').evaluate().isEmpty && find.bySemanticsLabel('How did it feel').evaluate().isEmpty, isFalse);
    await t.enterText(find.byType(TextField), 'Set up Me tonight. Called Mum after.');
    await t.pump();
    await _shot(t, 'w7-entry');
    await t.tap(find.text('Save it'));
    await _settle(t);
    expect(store.entries.single.text, 'Set up Me tonight. Called Mum after.');

    // 8. Your life.
    expect(find.text('Your first memory is here'), findsOneWidget);
    await _shot(t, 'w8-life');
    await t.tap(find.text('Open my diary'));
    await _settle(t);
    expect(store.settings['welcomed'], true);
    expect(find.text('Diary'), findsOneWidget);
  });

  testWidgets('a list shared to Me during the welcome is checked', (t) async {
    final store = await open(t);
    await t.tap(find.text('Start yours'));
    await _settle(t);
    await t.tap(find.text('No, I’m the first'));
    await _settle(t);
    shared = '{"me": "lines", "people": [{"id": "hana", "name": "Hana", "group": "friend", "met": 2006}], '
        '"connections": [{"kind": "friend", "a": "you", "b": "hana", "since": 2006}]}';
    await _fromAndroid(t, 'shared');
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await _settle(t);
    expect(find.text('Check before adding'), findsOneWidget);
    expect(find.textContaining('Shared to Me'), findsOneWidget);
    await t.tap(find.text('Add 1 person'));
    await _settle(t);
    expect(store.people.map((p) => p.name), contains('Hana'));
  });

  testWidgets('family’s people: which one is you, and everyone around you', (t) async {
    final family = (await t.runAsync(sampleStore))!;
    family.you.name = 'Noor';
    final message = familyMessage(family);
    expect(message, contains('"me": "people"'));
    expect(message, isNot(contains('Zara')), reason: 'friends stay out');
    expect(message, contains('Here are Noor’s people'));
    expect(message, isNot(contains('lentil')), reason: 'never an entry');
    final aisha = family.people.firstWhere((p) => p.name == 'Aisha');

    final store = await open(t);
    await t.tap(find.text('Start yours'));
    await _settle(t);
    await t.tap(find.text('Yes, they sent me their people'));
    await _settle(t);
    expect(find.text('Bring in what they sent'), findsOneWidget);
    await _shot(t, 'w2b-family-waiting');

    clip = message;
    await t.tap(find.text('I’ve copied it'));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await _settle(t);
    expect(find.text('Which one is you?'), findsOneWidget);
    await _shot(t, 'w2c-which-is-you');
    await t.tap(find.text('Aisha'));
    await t.pump();
    await t.tap(find.text('That’s me'));
    await _settle(t);
    expect(find.text('Check before adding'), findsOneWidget);
    await _shot(t, 'w2d-family-check');
    await t.tap(find.textContaining(RegExp(r'^Add \d+ people$')));
    await _settle(t);

    // Aisha's name and birth are yours now, and Noor (who sent it), Mom and
    // Nana sit around you.
    expect(store.you.name, 'Aisha');
    expect(store.you.since, aisha.since);
    expect([for (final id in store.parentsOf(store.you.id)) store.person(id)!.called], ['Mom']);
    final noor = store.people.firstWhere((p) => p.name == 'Noor');
    expect(store.relationToYou(noor.id), isNotNull);
    expect(store.people.map((p) => p.name), containsAll(['Nana', 'Grandpa', 'Dad', 'Layla']));
    expect(store.people.map((p) => p.name), isNot(contains('Imran')));
    // On to You, with the name filled in.
    expect(find.text('What should Me call you?'), findsOneWidget);
    expect(find.text('Aisha'), findsOneWidget);
  });

  test('family’s people keep "Mum" only for a brother or sister', () {
    final sara = DiaryStore.memory();
    sara.putPerson(sara.you..name = 'Sara');
    final leila = addFromSlot(sara, Slot.mum, 'Leila', const FuzzyDate.year(1962));
    final adam = addFromSlot(sara, Slot.sibling, 'Adam', null);
    final karim = addFromSlot(sara, Slot.partner, 'Karim', null);
    final file = FamilyFile.read(familyMessage(sara))!;
    expect(file.people.firstWhere((p) => p.name == 'Leila').nickname, 'Mum');

    String? called(String me) {
      final s = DiaryStore.memory();
      file.replyFor(s, me).applyTo(s);
      return s.people.firstWhere((p) => p.name == 'Leila').nickname;
    }

    expect(called(adam.id), 'Mum');
    expect(called(karim.id), isNull);
    expect(leila.nickname, 'Mum');
  });

  test('slots place people around you', () {
    final s = DiaryStore.memory();
    final you = s.you.id;
    final mum = addFromSlot(s, Slot.mum, 'Farah', const FuzzyDate.year(1968));
    final dad = addFromSlot(s, Slot.dad, '', null);
    expect(dad.name, 'Dad');
    expect(mum.nickname, 'Mum');
    final sis = addFromSlot(s, Slot.sibling, 'Zara', null);
    expect(s.parentsOf(sis.id).toSet(), {mum.id, dad.id});
    final gran = addFromSlot(s, Slot.grandparent, 'Nani', null, side: mum.id);
    expect(s.parentsOf(mum.id), [gran.id]);
    final partner = addFromSlot(s, Slot.partner, 'Imran', const FuzzyDate.year(2019));
    expect(partner.since, isNull, reason: 'the date is when you got together');
    expect(s.connections.firstWhere((c) => c.kind == Kind.partner && c.involves(you)).since?.year, 2019);
    final kid = addFromSlot(s, Slot.child, 'Sami', const FuzzyDate.year(2023));
    expect(s.parentsOf(kid.id).toSet(), {you, partner.id}, reason: 'your partner’s child too');
    final friend = addFromSlot(s, Slot.friend, 'Ali', const FuzzyDate.year(2010));
    expect(friend.group, PersonGroup.friend);
  });

  test('Handoff tells a list from the instructions', () {
    expect(Handoff.looksLikeList('```json\n{"me": "lines", "people": []}\n```'), isTrue);
    expect(Handoff.looksLikeList(jsonEncode({'me': 'people', 'people': []})), isTrue);
    expect(Handoff.looksLikeList('# Help me fill in my Life in the Me app\n"me": "lines"'), isFalse);
    expect(Handoff.looksLikeList('hello'), isFalse);
  });

  testWidgets('sending people: family ticked, friends picked', (t) async {
    t.view.physicalSize = const Size(390 * 3, 844 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final store = (await t.runAsync(sampleStore))!;
    final nav = GlobalKey<NavigatorState>();
    await t.pumpWidget(RepaintBoundary(
      key: _key,
      child: DiaryScope(store: store, child: MaterialApp(navigatorKey: nav, debugShowCheckedModeBanner: false, home: const SizedBox())),
    ));
    nav.currentState!.push(SendPeoplePage.route());
    await _settle(t);
    expect(find.text('Who to send'), findsOneWidget);
    expect(find.text('Send 6 people'), findsOneWidget, reason: 'the family, ticked');
    await t.tap(find.text('Zara'));
    await t.pump();
    await t.tap(find.text('Grandpa'));
    await t.pump();
    await _shot(t, 's1-who-to-send');
    expect(find.text('Send 6 people'), findsOneWidget);
    await t.tap(find.text('Send 6 people'));
    await _settle(t);
    final text = sent.single['text']! as String;
    expect(text, contains('Zara'));
    expect(text, isNot(contains('Grandpa')));
    expect(text, isNot(contains('Imran')));

    expect(find.text('Who to send'), findsNothing, reason: 'closed once sent');

    // Friends: All, then None.
    nav.currentState!.push(SendPeoplePage.route());
    await _settle(t);
    await t.tap(find.text('All').last);
    await t.pump();
    expect(find.text('Send 9 people'), findsOneWidget);
    await t.tap(find.text('None').first);
    await t.pump();
    expect(find.text('Send 3 people'), findsOneWidget);
  });

  test('friends in what was sent: a friend to the wife, the family to a friend', () async {
    final noor = await sampleStore();
    noor.putPerson(noor.you..name = 'Noor');
    String id(String name) => noor.people.firstWhere((p) => p.name == name).id;
    final file = FamilyFile.read(familyMessage(noor, only: {id('Layla'), id('Mom'), id('Zara'), id('Imran')}))!;
    expect(file.people.map((p) => p.name), ['Noor', 'Mom', 'Layla', 'Imran', 'Zara']);
    expect(file.people.firstWhere((p) => p.name == 'Zara').born, isNull, reason: 'when Noor met her is Noor’s');

    DiaryStore take(String me) {
      final s = DiaryStore.memory();
      file.replyFor(s, id(me)).applyTo(s);
      return s;
    }

    PersonGroup group(DiaryStore s, String name) => s.people.firstWhere((p) => p.name == name).group;

    final layla = take('Layla');
    expect(group(layla, 'Noor'), PersonGroup.family);
    expect(group(layla, 'Mom'), PersonGroup.family);
    expect(group(layla, 'Zara'), PersonGroup.friend);
    expect(layla.people.firstWhere((p) => p.name == 'Zara').since, isNull);

    final imran = take('Imran');
    expect(group(imran, 'Noor'), PersonGroup.friend);
    expect(group(imran, 'Mom'), PersonGroup.other);
    expect(group(imran, 'Zara'), PersonGroup.friend);
  });
}
