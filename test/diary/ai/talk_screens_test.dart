// Talk it through on screen: the talk, its cards, the model list and the
// ways in, with a stand-in model. With SHOTS=<dir> set, each is saved as a PNG:
//   SHOTS=/tmp/shots flutter test test/diary/ai/talk_screens_test.dart
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:me_diary/diary/ai/ai.dart' show ModelState;
import 'package:me_diary/diary/ai/download.dart';
import 'package:me_diary/diary/ai/ember.dart';
import 'package:me_diary/diary/ai/talk_ai.dart';
import 'package:me_diary/diary/ai/talk_models.dart';
import 'package:me_diary/diary/ai/talk_models_page.dart';
import 'package:me_diary/diary/ai/talk_page.dart';
import 'package:me_diary/diary/ai/talks.dart';
import 'package:me_diary/diary/diary_shell.dart';
import 'package:me_diary/diary/entry_page.dart';
import 'package:me_diary/diary/store.dart';
import 'package:me_diary/diary/theme.dart';

import '../sample.dart';
import 'talk_test.dart' show FakeBackend;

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

/// Replies at once, or, with a [gate], writes a word and waits until let go:
/// to see the page mid-reply.
class _Slow extends FakeBackend {
  Completer<void>? gate;

  @override
  Stream<String> send(String text, {void Function(ReplyStats stats)? onStats}) async* {
    sent.add(text);
    final g = gate;
    if (g == null) {
      yield 'Mm. That sounds like a lot to carry, and it makes sense it stayed with you. What part of it is still sitting with you now?';
      return;
    }
    yield 'Mm, ';
    await g.future;
    yield 'tell me more.';
  }
}

const _a55 = Device(ram: 7400000000, free: 41000000000, country: 'AE', name: 'samsung SM-A556E');

void main() {
  late DiaryStore store;
  late Directory dir;
  final nav = GlobalKey<NavigatorState>();

  setUpAll(_fonts);

  Future<void> app(WidgetTester t, {bool model = true}) async {
    t.view.physicalSize = const Size(390 * 3, 844 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.runAsync(() async {
      store = await sampleStore();
      dir = Directory.systemTemp.createTempSync('talk');
      Talks.reset(dir: Directory('${dir.path}/talks'));
      TalkAi.reset();
      if (model) {
        final m = TalkAi.models.first;
        // A stand-in file the size the list expects, without writing gigabytes.
        TalkAi.models = [
          TalkModel(
            id: m.id,
            name: m.name,
            maker: m.maker,
            file: ModelFile(m.file.name, m.file.url, 3, m.file.sha256),
            line: m.line,
            points: m.points,
            goodRam: m.goodRam,
            minRam: m.minRam,
            recommended: true,
          ),
          ...talkModels.skip(1),
        ];
        File('${dir.path}/talk/${m.id}/model.litertlm')
          ..createSync(recursive: true)
          ..writeAsBytesSync([1, 2, 3]);
        File('${dir.path}/talk.json').writeAsStringSync('{"chosen":"${m.id}"}');
      }
      await TalkAi.init(dir: dir, device: _a55);
    });
    await t.pumpWidget(
      RepaintBoundary(
        key: _key,
        child: DiaryScope(
          store: store,
          child: MaterialApp(navigatorKey: nav, theme: diaryTheme(), debugShowCheckedModeBanner: false, home: const SizedBox()),
        ),
      ),
    );
  }

  Future<void> open(WidgetTester t, Widget page) async {
    nav.currentState!.push(diaryRoute<void>((_) => page));
    await t.pump();
    // Reading saved talks and opening the model happen off the test clock.
    // Each file read finishes on the real clock and carries on on the test one.
    for (var i = 0; i < 8; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> say(WidgetTester t, String text) async {
    await t.enterText(find.byType(TextField), text);
    await t.pump();
    await t.tap(find.bySemanticsLabel('Send'));
    for (var i = 0; i < 30; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await t.pump(const Duration(milliseconds: 40));
    }
  }

  testWidgets('a new talk: the ember, a question, ways to start', (t) async {
    await app(t);
    await open(t, TalkPage(fresh: true, backend: FakeBackend()));
    expect(find.text('AI · ONLY ON THIS PHONE'), findsOneWidget);
    expect(find.text('Today was a lot'), findsOneWidget);
    await _shot(t, 'talk-1-empty');
  });

  testWidgets('a reply inks in; the talk is kept', (t) async {
    await app(t);
    final model = FakeBackend(['Oh no. Rough how, the kind where everything piles up, or one thing that really got to you?']);
    await open(t, TalkPage(fresh: true, backend: model));
    await t.enterText(find.byType(TextField), 'ugh today was rough');
    await t.pump();
    await t.tap(find.bySemanticsLabel('Send'));
    for (var i = 0; i < 6; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await t.pump(const Duration(milliseconds: 30));
    }
    await _shot(t, 'talk-2-inking');
    for (var i = 0; i < 30; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await t.pump(const Duration(milliseconds: 60));
    }
    await t.pump(const Duration(seconds: 1));
    expect(find.textContaining('everything piles up', findRichText: true), findsOneWidget);
    expect(model.sent.single, 'ugh today was rough');
    await say(t, 'work again. my manager blamed me for the release');
    await t.pump(const Duration(seconds: 1));
    await _shot(t, 'talk-3-replies');
  });

  testWidgets('while it writes: nothing drawn over the words, nothing turning; done: a ripple and a tap', (t) async {
    await app(t);
    final taps = <String>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') taps.add(call.arguments as String);
      return null;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final model = _Slow()..gate = Completer();
    await open(t, TalkPage(fresh: true, backend: model));

    // No layers or blurs drawn again with every frame: masks, filters,
    // fades, shadows.
    void plain() {
      expect(find.byType(ShaderMask), findsNothing);
      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.byType(Opacity), findsNothing);
      final shadows = [
        for (final d in t.widgetList<DecoratedBox>(find.byType(DecoratedBox)))
          if (d.decoration case BoxDecoration(:final boxShadow?) when boxShadow.isNotEmpty) d,
      ];
      expect(shadows, isEmpty);
    }

    await say(t, 'hi');
    expect(find.textContaining('Mm,', findRichText: true), findsOneWidget);
    expect(t.widgetList<Ember>(find.byType(Ember)).where((e) => e.animate), isEmpty);
    plain();
    expect(taps, isEmpty);
    await _shot(t, 'talk-2b-writing');

    model.gate!.complete();
    for (var i = 0; i < 4; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await t.pump(const Duration(milliseconds: 60));
    }
    expect(find.textContaining('tell me more', findRichText: true), findsOneWidget);
    expect(taps, ['HapticFeedbackType.lightImpact']);
    await t.pump(const Duration(milliseconds: 300));
    await _shot(t, 'talk-2c-ripple');
    await t.pump(const Duration(seconds: 2));
    plain();
  });

  testWidgets('scrolled up while it writes: the words wait, and a pill brings you back', (t) async {
    await app(t);
    final model = _Slow();
    await open(t, TalkPage(fresh: true, backend: model));
    // The pill showing, if it is: always there, grown or shrunk away.
    String? pill() {
      for (final label in ['Latest', 'New words']) {
        final f = find.ancestor(of: find.text(label), matching: find.byType(AnimatedScale));
        if (f.evaluate().isNotEmpty && t.widget<AnimatedScale>(f).scale == 1) return label;
      }
      return null;
    }

    for (var i = 0; i < 5; i++) {
      await say(t, 'Something happened today at work and I keep going over it, message $i');
    }
    expect(pill(), isNull);
    model.gate = Completer();
    await say(t, 'and another thing');
    await t.drag(find.byType(ListView), const Offset(0, 500));
    await t.pumpAndSettle();
    expect(pill(), 'New words');
    await _shot(t, 'talk-3b-new-words');
    await t.tap(find.text('New words'));
    await t.pumpAndSettle();
    expect(pill(), isNull);
    model.gate!.complete();
    for (var i = 0; i < 6; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await t.pump(const Duration(milliseconds: 60));
    }
  });

  testWidgets('your talks: by when, how long, which is open', (t) async {
    await app(t);
    final model = _Slow();
    await open(t, TalkPage(fresh: true, backend: model));
    await say(t, 'my sister called and we talked for an hour');
    await t.tap(find.bySemanticsLabel('Your talks'));
    for (var i = 0; i < 6; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('TODAY'), findsOneWidget);
    expect(find.textContaining('1 message · open now'), findsOneWidget);
    await _shot(t, 'talk-10-talks');
  });

  testWidgets('speed details, when turned on: where it ran and how fast, under each reply', (t) async {
    await app(t);
    TalkAi.instance.details = true;
    addTearDown(() => TalkAi.instance.details = false);
    final model = FakeBackend(['Long day. What was the hardest part?', 'Ugh, that’s a lot to carry. Did you get any time to yourself?'])
      ..stats = ReplyStats.fromMap(const {
        'mode': 'gpu+mtp',
        'first': 380,
        'read': 41,
        'readRate': 512.3,
        'wrote': 24,
        'writeRate': 34.6,
        'pieces': 11,
        'ms': 700,
        'tokens': 1186,
        'max': 4096,
      });
    await open(t, TalkPage(fresh: true, backend: model));
    expect(find.textContaining('loaded in 3.4 s'), findsOneWidget, reason: 'the load line on the empty talk');
    await _shot(t, 'talk-8-details-empty');
    await say(t, 'long day at work');
    model.stats = ReplyStats.fromMap(const {
      'mode': 'cpu',
      'threads': 4,
      'first': 431,
      'read': 19,
      'readRate': 61.0,
      'wrote': 30,
      'writeRate': 29.4,
      'pieces': 30,
      'ms': 1020,
      'tokens': 1262,
    });
    await say(t, 'everything, honestly');
    await t.pump(const Duration(seconds: 1));
    expect(find.text('GPU + DRAFTER'), findsOneWidget);
    expect(find.textContaining('0.38', findRichText: true), findsOneWidget);
    expect(find.text('CPU · 4 THREADS'), findsOneWidget);
    expect(find.textContaining('35\u00A0tok/s', findRichText: true), findsOneWidget);
    await _shot(t, 'talk-9-details');

    TalkAi.instance.details = false;
    TalkAi.instance.notifyListeners();
    await t.pump();
    expect(find.text('CPU · 4 THREADS'), findsNothing);
  });

  testWidgets('crisis words: helplines for this phone’s country, no model', (t) async {
    await app(t);
    final model = FakeBackend();
    await open(t, TalkPage(fresh: true, backend: model));
    await say(t, 'honestly i just want to die');
    await t.pump(const Duration(seconds: 1));
    expect(model.sent, isEmpty);
    expect(find.text('Call National support line · 800 4673'), findsOneWidget);
    expect(find.text('Emergency · 999'), findsOneWidget);
    await _shot(t, 'talk-4-crisis');
  });

  testWidgets('heavy words: a reply, and someone to call beside it', (t) async {
    await app(t);
    await open(t, TalkPage(fresh: true, backend: FakeBackend(['That sounds exhausting. I’m here. What’s weighing on you most?'])));
    await say(t, 'I can’t do this anymore, everything is too much');
    await t.pump(const Duration(seconds: 1));
    expect(find.text('Call 800 4673'), findsOneWidget);
    await _shot(t, 'talk-5-heavy');
  });

  testWidgets('after a while: a lighter day with someone, and Say hi', (t) async {
    await app(t);
    final nana = store.people.firstWhere((p) => p.name == 'Nana');
    final light = store.entries.firstWhere((e) => e.text.startsWith('Dinner at Nana'));
    final now = DateTime.now();
    final talk = SavedTalk(
      id: 'n',
      started: now.subtract(const Duration(minutes: 12)),
      lines: [
        TalkLine(who: Who.you, text: 'I feel kind of alone lately, even at home'),
        TalkLine(who: Who.ai, text: 'That sounds lonely, feeling far from people even when they’re close. What’s it been like?'),
        TalkLine(who: Who.you, text: 'just flat. like nobody really gets it'),
        TalkLine(who: Who.ai, text: 'Flat is a hard one to explain to anyone. You don’t have to explain it here.'),
        TalkLine(who: Who.nudge, person: nana.id, entry: light.id),
      ],
    );
    await t.runAsync(() => Talks.instance.save(talk));
    await open(t, TalkPage(talkId: 'n', backend: FakeBackend()));
    await t.pump(const Duration(seconds: 1));
    expect(find.text('Say hi to Nana'), findsOneWidget);
    await _shot(t, 'talk-6-nudge');
  });

  testWidgets('the model list: what each is like, and what this phone can run', (t) async {
    await app(t, model: false);
    await open(t, const TalkModelsPage());
    expect(find.text('Runs well'), findsWidgets);
    expect(find.text('Runs, slower'), findsOneWidget);
    expect(find.text('Recommended'), findsOneWidget);
    await _shot(t, 'models-1');
    await t.drag(find.byType(CustomScrollView), const Offset(0, -700));
    await t.pump(const Duration(milliseconds: 500));
    await _shot(t, 'models-2');
    // Downloading: the card fills with the AI's colours.
    TalkAi.instance
      ..state = ModelState.downloading
      ..progress = .34;
    await t.runAsync(() async {
      File('${dir.path}/talk.json').writeAsStringSync('{"chosen":"${talkModels.first.id}"}');
    });
    TalkAi.reset();
    await t.runAsync(() => TalkAi.init(dir: dir, device: _a55));
    TalkAi.instance
      ..state = ModelState.downloading
      ..progress = .34;
    nav.currentState!.pop();
    await open(t, const TalkModelsPage());
    expect(find.text('34% of 2.5 GB'), findsOneWidget);
    await _shot(t, 'models-3-downloading');
  });

  testWidgets('no model yet: the talk sends you to choose one', (t) async {
    await app(t, model: false);
    await open(t, TalkPage(fresh: true, backend: FakeBackend()));
    expect(find.text('Choose a model first'), findsOneWidget);
    await _shot(t, 'talk-7-no-model');
  });

  testWidgets('the ember: resting, working, small', (t) async {
    await app(t);
    await open(
      t,
      const ColoredBox(
        color: Tone.page,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 40,
            children: [
              Ember(size: 120, animate: false),
              Ember(size: 120, energy: 1, animate: false),
              Ember(size: 22, animate: false),
              Ember(size: 34, dim: true, animate: false),
            ],
          ),
        ),
      ),
    );
    await _shot(t, 'ember');
  });

  testWidgets('ways in: home, and an entry', (t) async {
    await app(t);
    nav.currentState!.push(DiaryShell.route());
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.bySemanticsLabel('Talk it through'), findsOneWidget);
    await _shot(t, 'way-1-home');
    final e = store.entries.firstWhere((e) => e.text.startsWith('Long walk with Zara'));
    await open(t, EntryPage(id: e.id));
    expect(find.text('Talk about this'), findsOneWidget);
    await _shot(t, 'way-2-entry');
    await t.tap(find.text('Talk about this'));
    await t.pump();
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await t.pump(const Duration(seconds: 1));
    expect(find.text('This one?'), findsOneWidget);
    await _shot(t, 'way-3-about');
  });
}
