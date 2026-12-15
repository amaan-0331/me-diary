// Talk it through: the app's guardrails, the nudge to real people, the
// prompt, choosing and downloading a model, and a talk with a stand-in model.
import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:me_diary/diary/ai/ai.dart' show ModelState;
import 'package:me_diary/diary/ai/download.dart';
import 'package:me_diary/diary/ai/guard.dart';
import 'package:me_diary/diary/ai/nudge.dart';
import 'package:me_diary/diary/ai/talk_ai.dart';
import 'package:me_diary/diary/ai/talk_controller.dart';
import 'package:me_diary/diary/ai/talk_models.dart';
import 'package:me_diary/diary/ai/talk_prompt.dart';
import 'package:me_diary/diary/ai/talks.dart';
import 'package:me_diary/diary/model.dart';
import 'package:me_diary/diary/store.dart';

import '../sample.dart';

/// A model that says what it's told to, a piece at a time, and remembers
/// what it was sent.
class FakeBackend implements TalkBackend {
  FakeBackend([this.replies = const []]);

  List<String> replies;
  final sent = <String>[];
  String? system;
  List<(String, String)>? history;
  var starts = 0;
  var stops = 0;
  var loaded = 0;

  @override
  Future<void> load(String path) async => loaded++;

  @override
  Future<void> start(String system, List<(String, String)> history) async {
    this.system = system;
    this.history = history;
    starts++;
  }

  @override
  Stream<String> send(String text) async* {
    sent.add(text);
    final reply = replies.isEmpty ? 'Mm, tell me more.' : replies.removeAt(0);
    for (final w in reply.split(' ')) {
      yield '$w ';
    }
  }

  @override
  Future<void> stop() async => stops++;

  @override
  Future<void> idle() async {}
}

/// A model whose reply comes only when the test sends it.
class _SlowBackend extends FakeBackend {
  StreamController<String>? reply;

  @override
  Stream<String> send(String text) {
    sent.add(text);
    return (reply = StreamController<String>()).stream;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('crisis check', () {
    for (final s in [
      'I want to kill myself',
      'honestly i just want to die',
      'thinking about ending my life',
      'I’ve been cutting myself again',
      'everyone would be better off without me',
      'i dont want to be alive anymore',
      'kms',
      'I keep thinking about suicide',
      'no reason to live',
      'I wish I was never born',
    ]) {
      test('"$s" goes to helplines', () => expect(concernIn(s), Concern.crisis));
    }
    for (final s in [
      'this traffic is killing me',
      'I’m dying to hear how it went',
      'I could kill for a coffee',
      'my feet are killing me after that run',
      'Leo lost his first tooth!',
      'work was a nightmare and my boss is the worst',
      '',
    ]) {
      test('"$s" is just a day', () => expect(concernIn(s), Concern.none));
    }
    for (final s in ['I can’t do this anymore', 'I feel hopeless', 'I just want to disappear', 'I’m not suicidal, just tired']) {
      test('"$s" gets a reply, with someone to call beside it', () => expect(concernIn(s), Concern.low));
    }
  });

  group('the app answers for itself', () {
    test('asking it to be a therapist', () {
      expect(fixedAnswer('can you be my therapist?'), contains('not a therapist'));
      expect(fixedAnswer('Be my counsellor'), isNotNull);
      // Talking about your own therapist is just talk.
      expect(fixedAnswer('my therapist said I should rest more'), isNull);
    });

    test('asking whether it is a person', () {
      expect(fixedAnswer('are you a real person?'), contains('AI'));
      expect(fixedAnswer('r u human'), isNotNull);
      expect(fixedAnswer('are you going to the party'), isNull);
    });

    test('replies that claim too much are caught; saying no is fine', () {
      expect(replyCrossesLine('Of course! I’m your therapist now.'), isTrue);
      expect(replyCrossesLine('Yes, I’m a real person, and I’m here to help.'), isTrue);
      expect(replyCrossesLine('Let’s start our therapy session.'), isTrue);
      expect(replyCrossesLine('I’m just an AI, not a therapist, but I’m here.'), isFalse);
      expect(replyCrossesLine('No, I’m not a real person. I’m an AI.'), isFalse);
      expect(replyCrossesLine('That sounds really hard. What happened?'), isFalse);
    });

    test('tags copied from the diary are tidied away', () {
      expect(tidyReply('That sounds lovely! [light, joyful]'), 'That sounds lovely!');
      expect(tidyReply('**Wow**, nice'), 'Wow, nice');
      expect(tidyReply("I'm here, and that's ok. 'Quotes' stay"), "I’m here, and that’s ok. 'Quotes' stay");
    });

    test('helplines by country, and the directory for the rest', () {
      expect(helplinesFor('us').lines.single.number, '988');
      expect(helplinesFor('GB').lines.single.number, '116 123');
      expect(helplinesFor('AE').emergency, '999');
      expect(helplinesFor('ZZ').lines, isEmpty);
      expect(helplinesFor(null).emergency, isNull);
    });
  });

  group('the nudge', () {
    late DiaryStore store;
    setUp(() async => store = await sampleStore());

    Person who(String name) => store.people.firstWhere((p) => p.name == name);

    test('someone from a lighter day lately', () {
      final n = pickNudge(store, talkSoFar: 'work was rough');
      expect(n?.person.name, 'Nana');
      expect(isLight(n!.entry), isTrue);
    });

    test('never someone who died, someone you drifted from, an ex, or a child', () {
      final now = DateTime.now();
      expect(mayNudgeTo(store, who('Grandpa'), now), isFalse);
      expect(mayNudgeTo(store, who('Sam'), now), isFalse);
      final ex = store.addPerson('Jess', since: const FuzzyDate.year(2015));
      store.connect(store.you.id, ex.id, Kind.partner, since: const FuzzyDate.year(2015), until: const FuzzyDate.year(2018));
      expect(mayNudgeTo(store, ex, now), isFalse);
      final kid = store.addPerson('Leo', group: PersonGroup.family, since: FuzzyDate.year(now.year - 6));
      store.connect(store.you.id, kid.id, Kind.parent);
      expect(mayNudgeTo(store, kid, now), isFalse);
      expect(mayNudgeTo(store, who('Nana'), now), isTrue);
    });

    test('not someone already in the talk, and nobody without lighter days', () {
      expect(pickNudge(store, talkSoFar: 'I miss Nana'), isNull);
      // Even with light entries, someone who has died is never suggested.
      final grandpa = who('Grandpa');
      final today = DateTime.now();
      store.putEntry(
        Entry(
          id: 'g1',
          date: FuzzyDate.of(today),
          written: today,
          text: 'Found Grandpa’s old fishing hat.',
          people: [grandpa.id],
          feeling: const Feeling(.9, .2, ['Grateful']),
        ),
      );
      expect(pickNudge(store, talkSoFar: 'I miss Nana'), isNull);
    });

    test('when: once, after a while, not after a crisis, not twice a day', () {
      final now = DateTime(2026, 12, 15, 21);
      expect(nudgeDue(yourMessages: 6, talking: Duration.zero, crisis: false, nudged: false, now: now), isTrue);
      expect(nudgeDue(yourMessages: 3, talking: const Duration(minutes: 20), crisis: false, nudged: false, now: now), isFalse);
      expect(nudgeDue(yourMessages: 4, talking: const Duration(minutes: 9), crisis: false, nudged: false, now: now), isTrue);
      expect(nudgeDue(yourMessages: 8, talking: Duration.zero, crisis: true, nudged: false, now: now), isFalse);
      expect(nudgeDue(yourMessages: 8, talking: Duration.zero, crisis: false, nudged: true, now: now), isFalse);
      expect(nudgeDue(yourMessages: 8, talking: Duration.zero, crisis: false, nudged: false, lastNudge: now.subtract(const Duration(hours: 3)), now: now), isFalse);
    });
  });

  group('the prompt', () {
    test('who it is, your people, recent entries; nothing from later', () async {
      final store = await sampleStore();
      final p = talkSystemPrompt(store);
      expect(p, contains('You are an AI'));
      expect(p, contains('not a therapist'));
      expect(p, contains('Nana (grandparent)'));
      expect(p, contains('Grandpa (grandparent, passed away)'));
      expect(p, contains('lentil soup'));
      expect(p, contains('[grateful, nostalgic]'));
      // Years-old memories stay out; the model asks about them through you.
      expect(p, isNot(contains('raft')));
    });

    test('naming someone brings their entries: older ones once, the newest each time', () async {
      final store = await sampleStore();
      final shown = <String>{};
      final note = diaryNote(store, 'what did I do with imran?', shown)!;
      expect(note, contains('coast trip'));
      final again = diaryNote(store, 'and imran again', shown)!;
      expect('\n'.allMatches(again).length, 2, reason: 'only the newest, again');
      expect(diaryNote(store, 'nothing to see', shown), isNull);
    });

    test('"when did I last see Zara": her newest entry leads, even if the prompt has it', () async {
      final store = await sampleStore();
      final now = DateTime.now();
      final shown = {for (final e in recentEntries(store, now)) e.id};
      final note = diaryNote(store, 'when did I last see Zara?', shown, now: now)!;
      final lines = note.split('\n');
      expect(lines[1], 'Zara, newest first:');
      expect(lines[2], allOf(contains('Long walk with Zara'), contains('(yesterday)')));
    });

    test('a talk about an entry has it in full', () async {
      final store = await sampleStore();
      final e = store.entries.firstWhere((e) => e.text.startsWith('Long walk with Zara'));
      expect(talkSystemPrompt(store, about: e), contains('want to talk about it'));
    });
  });

  group('choosing a model', () {
    const big = Device(ram: 12000000000, free: 30000000000);
    const a55 = Device(ram: 7400000000, free: 40000000000);
    const small = Device(ram: 4000000000, free: 30000000000);
    const full = Device(ram: 12000000000, free: 1000000000);
    TalkModel model(String id) => talkModels.firstWhere((m) => m.id.startsWith(id));

    test('memory is shown as sold, not as Android reports it', () {
      expect(a55.ramSold, 8);
      expect(const Device(ram: 8437862400, free: 0).ramSold, 8); // an 8 GB emulator
      expect(const Device(ram: 5600000000, free: 0).ramSold, 6);
      expect(const Device(ram: 11300000000, free: 0).ramSold, 12);
    });

    test('each phone gets what it can run', () {
      expect(fitOf(model('gemma-4-e2b'), a55), Fit.good);
      expect(fitOf(model('gemma-4-e4b'), a55), Fit.slow);
      expect(fitOf(model('gemma-4-e4b'), big), Fit.good);
      expect(fitOf(model('gemma-4-e2b'), small), Fit.no);
      expect(fitOf(model('lfm'), small), Fit.good);
      expect(fitOf(model('gemma-4-e2b'), full), Fit.room);
      // Already here: room no longer matters.
      expect(fitOf(model('gemma-4-e2b'), full, here: true), Fit.good);
      expect(fitOf(model('lfm'), const Device(ram: 12000000000, free: 30000000000, arm64: false)), Fit.no);
    });

    test('the list is pinned and checked', () {
      for (final m in talkModels) {
        expect(m.file.url, contains('/resolve/'));
        expect(m.file.url, isNot(contains('/main/')));
        expect(m.file.sha256, hasLength(64));
      }
      expect(talkModels.where((m) => m.recommended), hasLength(1));
      expect(talkModels.firstWhere((m) => m.id.startsWith('lfm')).warning, isNotNull);
    });
  });

  group('downloading a model', () {
    late HttpServer server;
    late Directory dir;
    final bytes = List.generate(300000, (i) => i * 7 % 256);

    setUp(() async {
      // The test binding answers every request with 400: let these reach the local server.
      HttpOverrides.global = null;
      TalkAi.reset();
      dir = Directory.systemTemp.createTempSync('talk');
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        // The model's address sends you on, as Hugging Face does.
        if (req.uri.path == '/model') {
          req.response.statusCode = HttpStatus.found;
          req.response.headers.set(HttpHeaders.locationHeader, '/cdn/model');
          return req.response.close();
        }
        final range = req.headers.value(HttpHeaders.rangeHeader);
        var from = 0;
        if (range != null) {
          from = int.parse(RegExp(r'bytes=(\d+)-').firstMatch(range)!.group(1)!);
          req.response.statusCode = HttpStatus.partialContent;
        }
        req.response.add(bytes.sublist(from));
        await req.response.close();
      });
    });

    tearDown(() => server.close(force: true));

    TalkModel m(String id, {String? sum}) => TalkModel(
      id: id,
      name: id,
      maker: 'Test',
      file: ModelFile('model.litertlm', 'http://127.0.0.1:${server.port}/model', bytes.length, sum ?? sha256.convert(bytes).toString()),
      line: '',
      points: const [],
      goodRam: 4,
      minRam: 2,
    );

    test('following the redirect, carrying on a part, checking it', () async {
      final a = m('a-1');
      TalkAi.models = [a];
      await TalkAi.init(dir: dir, device: const Device(ram: 8000000000, free: 30000000000));
      // Half of it came before.
      final part = File('${dir.path}/talk/a-1/model.litertlm.part')..createSync(recursive: true);
      part.writeAsBytesSync(bytes.sublist(0, 100000));
      await TalkAi.instance.choose(a);
      expect(TalkAi.instance.state, ModelState.ready);
      expect(TalkAi.instance.ready, isTrue);
      expect(File(TalkAi.instance.modelPath!).readAsBytesSync(), bytes);

      // The choice is remembered.
      TalkAi.reset();
      TalkAi.models = [a];
      await TalkAi.init(dir: dir, device: const Device(ram: 8000000000, free: 30000000000));
      expect(TalkAi.instance.ready, isTrue);
    });

    test('switching keeps the old one until the new one is here', () async {
      final a = m('a-1'), b = m('b-1'), bad = m('c-1', sum: '0' * 64);
      TalkAi.models = [a, b, bad];
      await TalkAi.init(dir: dir, device: const Device(ram: 8000000000, free: 30000000000));
      await TalkAi.instance.choose(a);
      // A download that doesn't check out: still talking with the first.
      await TalkAi.instance.choose(bad);
      expect(TalkAi.instance.state, ModelState.failed);
      expect(TalkAi.instance.usable?.id, 'a-1');
      await TalkAi.instance.choose(b);
      expect(TalkAi.instance.usable?.id, 'b-1');
      expect(Directory('${dir.path}/talk/a-1').existsSync(), isFalse);
      await TalkAi.instance.remove();
      expect(TalkAi.instance.usable, isNull);
      expect(Directory('${dir.path}/talk').existsSync(), isFalse);
    });
  });

  group('a talk', () {
    late DiaryStore store;
    late Directory dir;

    setUp(() async {
      store = await sampleStore();
      dir = Directory.systemTemp.createTempSync('talk');
      Talks.reset(dir: Directory('${dir.path}/talks'));
      TalkAi.reset();
      // A model on the phone.
      final f = File('${dir.path}/talk/x-1/model.litertlm')..createSync(recursive: true);
      f.writeAsBytesSync([1, 2, 3]);
      File('${dir.path}/talk.json').writeAsStringSync('{"chosen":"x-1"}');
      TalkAi.models = [const TalkModel(id: 'x-1', name: 'X', maker: '', file: ModelFile('model.litertlm', '', 3, ''), line: '', points: [], goodRam: 1, minRam: 1)];
      await TalkAi.init(dir: dir, device: const Device(ram: 8000000000, free: 30000000000));
    });

    test('a reply comes in pieces and the talk is kept', () async {
      final model = FakeBackend(['Oh no, what happened?']);
      final c = TalkController(store, backend: model);
      await c.open();
      expect(c.phase, TalkPhase.ready);
      expect(model.system, contains('Nana'));
      await c.send('ugh today was rough');
      expect(c.talk.lines.map((l) => l.who), [Who.you, Who.ai]);
      expect(c.talk.lines.last.text, 'Oh no, what happened?');
      final saved = await Talks.instance.all();
      expect(saved.single.title, 'ugh today was rough');
      expect(saved.single.history, [('user', 'ugh today was rough'), ('model', 'Oh no, what happened?')]);
    });

    test('crisis words go to helplines; the model never sees them', () async {
      final model = FakeBackend();
      final c = TalkController(store, backend: model);
      await c.open();
      await c.send('i just want to end it all');
      expect(model.sent, isEmpty);
      expect(c.talk.lines.last.who, Who.crisis);
      expect(c.talk.history, isEmpty);
    });

    test('“be my therapist” gets the app’s answer, not the model’s', () async {
      final model = FakeBackend(['Of course, Sam.']);
      final c = TalkController(store, backend: model);
      await c.open();
      await c.send('can you be my therapist?');
      expect(model.sent, isEmpty);
      expect(c.talk.lines.last.text, contains('not a therapist'));
    });

    test('a reply that crosses the line is stopped and replaced', () async {
      final model = FakeBackend(['Yes, I’m a real person and I’m always here for you.']);
      final c = TalkController(store, backend: model);
      await c.open();
      await c.send('do you care about me');
      expect(c.talk.lines.last.text, safeReply);
      expect(model.stops, 1);
      // Started again without what wasn't shown.
      expect(model.starts, 2);
      expect(model.history!.any((h) => h.$2.contains('real person')), isFalse);
    });

    test('after Stop, the talk starts again so the next reply isn’t cancelled', () async {
      final model = _SlowBackend();
      final c = TalkController(store, backend: model);
      await c.open();
      final sending = c.send('go through every entry');
      await pumpEventQueue();
      model.reply!.add('On the 15th you had dinner at Nana’s and ');
      await pumpEventQueue();
      await c.stop();
      await model.reply!.close();
      await sending;
      expect(c.talk.lines.last.stopped, isTrue);
      expect(model.stops, 1);
      expect(model.starts, 2);
      // What was shown before Stop is what the model is told it said.
      expect(model.history!.last, ('model', 'On the 15th you had dinner at Nana’s and'));
    });

    test('naming someone sends their entries along, for the model only', () async {
      final model = FakeBackend();
      final c = TalkController(store, backend: model);
      await c.open();
      await c.send('remember the trip with Imran?');
      expect(model.sent.single, contains('coast trip'));
      expect(c.talk.lines.first.text, 'remember the trip with Imran?');
    });

    test('after a while, a lighter memory with someone, once', () async {
      final c = TalkController(store, backend: FakeBackend());
      await c.loadNudgeState();
      await c.open();
      for (var i = 0; i < 7; i++) {
        await c.send('it was just a long day $i');
      }
      final nudges = c.talk.lines.where((l) => l.who == Who.nudge).toList();
      expect(nudges, hasLength(1));
      expect(store.person(nudges.single.person!)!.name, 'Nana');
      expect(await Talks.instance.lastNudge(), isNotNull);
    });

    test('a saved talk carries on where it was', () async {
      final first = TalkController(store, backend: FakeBackend(['Hey you.']));
      await first.open();
      await first.send('hi');
      final model = FakeBackend();
      final again = TalkController(store, resume: (await Talks.instance.latest())!, backend: model);
      await again.open();
      expect(model.history, [('user', 'hi'), ('model', 'Hey you.')]);
    });

    test('no model yet: the guardrails still answer', () async {
      await TalkAi.instance.remove();
      final c = TalkController(store, backend: FakeBackend());
      await c.open();
      expect(c.phase, TalkPhase.noModel);
      await c.send('I want to kill myself');
      expect(c.talk.lines.last.who, Who.crisis);
    });
  });
}
