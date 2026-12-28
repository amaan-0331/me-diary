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
import 'package:me_diary/diary/ai/talk_engine.dart';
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
  bool? mtp;

  /// What the phone says the window holds after each reply (none: it doesn't).
  int? tokens;

  /// How each reply was written, as the phone would say.
  ReplyStats? stats;

  @override
  Future<Loaded?> load(String path, {bool mtp = false}) async {
    loaded++;
    this.mtp = mtp;
    return Loaded(mode: mtp ? 'gpu+mtp' : 'cpu', threads: mtp ? 0 : 4, ms: 3400);
  }

  @override
  Future<void> start(String system, List<(String, String)> history) async {
    this.system = system;
    this.history = history;
    starts++;
  }

  @override
  Stream<String> send(String text, {void Function(ReplyStats stats)? onStats}) async* {
    sent.add(text);
    final reply = replies.isEmpty ? 'Mm, tell me more.' : replies.removeAt(0);
    for (final w in reply.split(' ')) {
      yield '$w ';
    }
    if (stats != null || tokens != null) onStats?.call(stats ?? ReplyStats(window: tokens));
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
  Stream<String> send(String text, {void Function(ReplyStats stats)? onStats}) {
    sent.add(text);
    return (reply = StreamController<String>()).stream;
  }
}

/// A model that takes its time to load, until the test lets it.
class _WakingBackend extends FakeBackend {
  final loading = Completer<void>();

  @override
  Future<Loaded?> load(String path, {bool mtp = false}) async {
    final l = await super.load(path, mtp: mtp);
    await loading.future;
    return l;
  }
}

/// A model whose replies fail (a graphics driver that gave up, say) until
/// it's loaded again.
class _FailingBackend extends FakeBackend {
  var failing = true;

  @override
  Future<Loaded?> load(String path, {bool mtp = false}) async {
    final l = await super.load(path, mtp: mtp);
    if (loaded > 1) failing = false;
    return l;
  }

  @override
  Stream<String> send(String text, {void Function(ReplyStats stats)? onStats}) => failing ? Stream.error(Exception('GPU lost')) : super.send(text, onStats: onStats);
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

    test('nobody, and no memory, you asked not to be brought up', () {
      final n = pickNudge(store, talkSoFar: 'work was rough')!;
      store.hushEntry(n.entry.id, true);
      expect(pickNudge(store, talkSoFar: 'work was rough')?.entry.id, isNot(n.entry.id));
      store.hushEntry(n.entry.id, false);
      store.hushPerson(n.person.id, true);
      expect(pickNudge(store, talkSoFar: 'work was rough')?.person.id, isNot(n.person.id));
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

    test('recent entries are kept short: the phone reads them all first', () async {
      final store = await sampleStore();
      final now = DateTime.now();
      for (var i = 0; i < 12; i++) {
        store.putEntry(
          Entry(
            id: 'long$i',
            date: FuzzyDate.of(now.subtract(Duration(days: i))),
            written: now,
            text: 'A long day. ' * 40,
          ),
        );
      }
      final recent = recentEntries(store, now);
      expect(recent.length, lessThanOrEqualTo(10));
      expect(recent.fold(0, (a, e) => a + e.text.length.clamp(0, 280)), lessThanOrEqualTo(1600));
      expect(recent, isNotEmpty);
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

  group('downloading in pieces', () {
    late HttpServer server;
    late Directory dir;
    final bytes = List.generate(300000, (i) => (i * 31 + i ~/ 977) % 256);
    final sum = sha256.convert(bytes).toString();
    final asked = <String?>[];
    var ranges = true;
    var dropOnce = false;

    setUp(() async {
      HttpOverrides.global = null;
      dir = Directory.systemTemp.createTempSync('pieces');
      asked.clear();
      ranges = true;
      dropOnce = false;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        if (req.uri.path == '/model') {
          req.response.statusCode = HttpStatus.found;
          req.response.headers.set(HttpHeaders.locationHeader, '/cdn/model');
          return req.response.close();
        }
        final range = req.headers.value(HttpHeaders.rangeHeader);
        asked.add(range);
        var from = 0, to = bytes.length;
        if (range != null && ranges) {
          final m = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(range)!;
          from = int.parse(m[1]!);
          if (m[2]!.isNotEmpty) to = int.parse(m[2]!) + 1;
          req.response.statusCode = HttpStatus.partialContent;
        }
        if (dropOnce && from > 0) {
          // A connection that breaks partway through a piece.
          dropOnce = false;
          req.response.contentLength = to - from;
          final socket = await req.response.detachSocket();
          socket.add(bytes.sublist(from, from + (to - from) ~/ 2));
          await socket.flush();
          socket.destroy();
          return;
        }
        req.response.add(bytes.sublist(from, to));
        await req.response.close();
      });
    });

    tearDown(() => server.close(force: true));

    ModelFile file() => ModelFile('model.litertlm', 'http://127.0.0.1:${server.port}/model', bytes.length, sum);

    Future<bool> fetch(File out, {bool Function()? cancelled, void Function(int)? onBytes}) {
      final http = modelClient();
      return fetchModelFile(
        http,
        file(),
        out,
        onBytes: onBytes ?? (_) {},
        cancelled: cancelled ?? () => false,
        connections: 3,
        piece: 40000,
        parallelAt: 1,
      ).whenComplete(() => http.close(force: true));
    }

    test('several connections, each piece in its place, checked', () async {
      final out = File('${dir.path}/model.litertlm');
      expect(await fetch(out), isTrue);
      expect(out.readAsBytesSync(), bytes);
      expect(File('${out.path}.part.plan').existsSync(), isFalse);
      expect(asked.where((r) => r != null && r.endsWith('-39999')), isNotEmpty, reason: 'asked for pieces, not the whole file');
      expect(asked.length, greaterThanOrEqualTo(8));
    });

    test('stopped partway, it carries on from each piece, not from the start', () async {
      final out = File('${dir.path}/model.litertlm');
      var have = 0;
      expect(await fetch(out, onBytes: (n) => have = n, cancelled: () => have > 100000), isFalse);
      expect(File('${out.path}.part.plan').existsSync(), isTrue);
      asked.clear();
      expect(await fetch(out), isTrue);
      expect(out.readAsBytesSync(), bytes);
      expect(asked, isNot(contains('bytes=0-39999')), reason: 'the first piece was already here');
    });

    test('a part from one connection (the app before) is kept', () async {
      final out = File('${dir.path}/model.litertlm');
      File('${out.path}.part').writeAsBytesSync(bytes.sublist(0, 123456));
      expect(await fetch(out), isTrue);
      expect(out.readAsBytesSync(), bytes);
      for (final r in asked.whereType<String>()) {
        expect(int.parse(RegExp(r'bytes=(\d+)').firstMatch(r)![1]!), greaterThanOrEqualTo(123456));
      }
    });

    test('a dropped connection: the piece is asked for again', () async {
      dropOnce = true;
      final out = File('${dir.path}/model.litertlm');
      expect(await fetch(out), isTrue);
      expect(out.readAsBytesSync(), bytes);
    });

    test('a server that sends only whole files: one connection, from the start', () async {
      ranges = false;
      final out = File('${dir.path}/model.litertlm');
      expect(await fetch(out), isTrue);
      expect(out.readAsBytesSync(), bytes);
      expect(File('${out.path}.part.plan').existsSync(), isFalse);
    });

    test('a file that doesn\'t check out is thrown away', () async {
      final out = File('${dir.path}/model.litertlm');
      final http = modelClient();
      final bad = ModelFile('model.litertlm', file().url, bytes.length, '0' * 64);
      await expectLater(
        fetchModelFile(http, bad, out, onBytes: (_) {}, cancelled: () => false, connections: 3, piece: 40000, parallelAt: 1),
        throwsA(isA<HttpException>()),
      );
      http.close(force: true);
      expect(File('${out.path}.part').existsSync(), isFalse);
      expect(File('${out.path}.part.plan').existsSync(), isFalse);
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

    test('saved again before the last save is done: both finish, the newest words stay', () async {
      final t = SavedTalk(id: 'twice', started: DateTime(2026))..lines.add(TalkLine(who: Who.you, text: 'one', at: DateTime(2026)));
      for (var i = 0; i < 20; i++) {
        final saves = <Future<void>>[];
        for (final words in ['two $i', 'three $i']) {
          t.lines.add(TalkLine(who: Who.you, text: words, at: DateTime(2026)));
          saves.add(Talks.instance.save(t));
        }
        await Future.wait(saves);
        expect((await Talks.instance.all()).single.lines.last.text, 'three $i');
      }
      // Deleted while a save is on its way: it stays deleted.
      final late = Talks.instance.save(t);
      await Talks.instance.delete(t.id);
      await late;
      expect(await Talks.instance.all(), isEmpty);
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

    test('a message sent while it wakes shows at once and goes when it’s ready', () async {
      final model = _WakingBackend();
      final c = TalkController(store, backend: model);
      final opening = c.open();
      await pumpEventQueue();
      expect(c.phase, TalkPhase.waking);
      final sending = c.send('hey');
      await pumpEventQueue();
      expect(c.talk.lines.map((l) => l.who), [Who.you, Who.ai]);
      expect(c.live, isNotNull);
      expect(model.sent, isEmpty);
      model.loading.complete();
      await opening;
      await sending;
      expect(model.sent, ['hey']);
      expect(c.talk.lines.last.text, 'Mm, tell me more.');
      expect(c.phase, TalkPhase.ready);
    });

    test('the reply’s words come on their own, not as a change to the whole talk', () async {
      final model = FakeBackend(['one two three four']);
      final c = TalkController(store, backend: model);
      await c.open();
      var changes = 0, words = 0;
      c.addListener(() => changes++);
      c.written.addListener(() => words++);
      await c.send('hi');
      expect(words, 4);
      expect(changes, lessThan(4));
    });

    test('when the phone says the window is nearly full, it starts again with less', () async {
      final model = FakeBackend()..tokens = 3500;
      final c = TalkController(store, backend: model);
      await c.open();
      for (var i = 0; i < 6; i++) {
        await c.send('message $i ${'and more words ' * 20}');
      }
      await pumpEventQueue();
      expect(model.starts, greaterThan(2));
      expect(model.history!.length, lessThan(c.talk.history.length));
      // Still starts with you.
      expect(model.history!.first.$1, 'user');
    });

    test('a short talk isn’t started again', () async {
      final model = FakeBackend()..tokens = 900;
      final c = TalkController(store, backend: model);
      await c.open();
      await c.send('hi');
      await c.send('how are you');
      await pumpEventQueue();
      expect(model.starts, 1);
    });

    test('a reply that fails: loaded again, and the talk carries on', () async {
      final model = _FailingBackend();
      final c = TalkController(store, backend: model);
      await c.open();
      await c.send('hello?');
      expect(c.talk.lines.last.text, contains('lost my words'));
      await pumpEventQueue();
      expect(model.loaded, 2);
      await c.send('hello again');
      expect(c.talk.lines.last.text, 'Mm, tell me more.');
    });

    test('Gemma brings its drafter; others don’t', () async {
      final model = FakeBackend();
      await TalkController(store, backend: model).open();
      expect(model.mtp, isFalse);
      expect(talkModels.where((m) => m.mtp).map((m) => m.id), everyElement(startsWith('gemma')));
    });

    test('speed details: kept with the reply (timings, never words), and the switch is remembered', () async {
      final model = FakeBackend(['Hey.'])
        ..stats = ReplyStats.fromMap(const {
          'mode': 'gpu+mtp',
          'first': 420,
          'read': 94,
          'readRate': 249.4,
          'wrote': 28,
          'writeRate': 31.2,
          'pieces': 12,
          'ms': 900,
          'tokens': 1204,
          'max': 4096,
        });
      final c = TalkController(store, backend: model);
      await c.open();
      expect(c.loaded?.ms, 3400);
      await c.send('hi');
      final s = c.talk.lines.last.stats!;
      expect(s.drafter, isTrue);
      expect(s.rate, 31.2);
      expect(s.window, 1204);
      final again = (await Talks.instance.latest())!.lines.last.stats!;
      expect(again.firstMs, 420);
      expect(again.toJson().keys, isNot(contains('text')));

      expect(TalkAi.instance.details, isFalse);
      await TalkAi.instance.setDetails(true);
      TalkAi.reset();
      await TalkAi.init(dir: dir, device: const Device(ram: 8000000000, free: 30000000000));
      expect(TalkAi.instance.details, isTrue);
    });

    test('without token counts, the speed comes from the pieces', () {
      final s = ReplyStats.fromMap(const {'mode': 'cpu', 'threads': 4, 'pieces': 30, 'ms': 1000, 'tokens': -1});
      expect(s.rate, 30);
      expect(s.window, isNull);
      expect(s.gpu, isFalse);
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
