// AI on this phone: the model download (against a local server), its state,
// and feeling suggestions with a stand-in for the native model.
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:me_diary/diary/ai/ai.dart';
import 'package:me_diary/diary/ai/feelings.dart';
import 'package:me_diary/diary/ai/wordpiece.dart';
import 'package:me_diary/diary/model.dart';
import 'package:me_diary/diary/suggestion_row.dart';

/// A stand-in for the model: each text's token ids, counted into 384 slots
/// and normalised, so the same words make the same vector.
Float32List fakeEmbed(Int32List ids) {
  final v = Float32List(384);
  for (final id in ids) {
    v[id % 384] += 1;
  }
  final n = sqrt(v.fold(0.0, (a, x) => a + x * x));
  for (var i = 0; i < v.length; i++) {
    v[i] /= n;
  }
  return v;
}

int embedCalls = 0;
bool supported = true;

void mockModel() {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('me/ai'), (call) async {
    switch (call.method) {
      case 'supported':
        return supported;
      case 'embed':
        embedCalls++;
        return [for (final ids in (call.arguments as Map)['ids'] as List) fakeEmbed(ids as Int32List)];
    }
    return null;
  });
}

/// Serves [files] by name, with Range, counting what was asked.
class Server {
  Server(this.files);

  final Map<String, List<int>> files;
  late HttpServer _http;
  final ranges = <String?>[];

  /// Stop after this many bytes of a response, like a dropped connection.
  int? cutAfter;

  Future<void> start() async {
    _http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _http.listen((req) async {
      final body = files[req.uri.pathSegments.last];
      if (body == null) {
        req.response.statusCode = 404;
        return req.response.close();
      }
      final range = req.headers.value(HttpHeaders.rangeHeader);
      ranges.add(range);
      var from = 0;
      if (range != null) {
        from = int.parse(RegExp(r'bytes=(\d+)-').firstMatch(range)!.group(1)!);
        req.response.statusCode = HttpStatus.partialContent;
      }
      final part = body.sublist(from);
      final cut = cutAfter;
      if (cut != null && cut < part.length) {
        req.response.contentLength = part.length;
        cutAfter = null;
        final socket = await req.response.detachSocket();
        socket.add(part.sublist(0, cut));
        await socket.flush();
        socket.destroy();
        return;
      }
      req.response.contentLength = part.length;
      req.response.add(part);
      await req.response.close();
    });
  }

  String url(String name) => 'http://127.0.0.1:${_http.port}/$name';

  Future<void> stop() => _http.close(force: true);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late Server server;
  final vocab = File('test/fixtures/ai/e5-small-vocab.txt').readAsBytesSync();
  final model = List.generate(200000, (i) => i * 7 % 251);

  List<ModelFile> files({String? modelSum}) => [
    ModelFile('model.tflite', server.url('m.tflite'), model.length, modelSum ?? sha256.convert(model).toString()),
    ModelFile('vocab.txt', server.url('vocab.txt'), vocab.length, sha256.convert(vocab).toString()),
  ];

  setUp(() async {
    // flutter_test answers every request with 400; these go to the local server.
    HttpOverrides.global = null;
    dir = Directory.systemTemp.createTempSync('ai_test');
    Ai.reset();
    server = Server({'m.tflite': model, 'vocab.txt': vocab});
    await server.start();
    Ai.files = files();
    embedCalls = 0;
    supported = true;
    mockModel();
  });

  tearDown(() async {
    await server.stop();
    dir.deleteSync(recursive: true);
  });

  test('a new phone asks: the banner shows until answered or closed', () async {
    await Ai.init(dir: dir);
    expect(Ai.instance.on, isNull);
    expect(Ai.instance.showBanner, isTrue);
    await Ai.instance.hideBanner();
    expect(Ai.instance.showBanner, isFalse);

    // Remembered on this phone.
    Ai.reset();
    Ai.files = files();
    await Ai.init(dir: dir);
    expect(Ai.instance.showBanner, isFalse);
    expect(Ai.instance.on, isNull);
  });

  test('turning it on downloads, checks and prepares the model', () async {
    await Ai.init(dir: dir);
    final seen = <ModelState>[];
    Ai.instance.addListener(() => seen.add(Ai.instance.state));
    await Ai.instance.setOn(true);

    expect(Ai.instance.state, ModelState.ready);
    expect(Ai.instance.ready, isTrue);
    expect(Ai.instance.showBanner, isFalse);
    expect(seen, containsAllInOrder([ModelState.downloading, ModelState.preparing, ModelState.ready]));
    expect(File('${Ai.instance.modelPath}/model.tflite').readAsBytesSync(), model);
    expect(Directory(Ai.instance.modelPath).listSync().whereType<File>().any((f) => f.path.contains('examples-')), isTrue);

    // The examples were worked out once; the next start uses them as kept.
    final calls = embedCalls;
    Ai.reset();
    Ai.files = files();
    await Ai.init(dir: dir);
    expect(Ai.instance.ready, isTrue);
    final f = await Feelings.get();
    expect(f, isNotNull);
    expect(embedCalls, calls);
  });

  test('a dropped download carries on from where it stopped', () async {
    server.cutAfter = 50000;
    await Ai.init(dir: dir);
    await Ai.instance.setOn(true);
    expect(Ai.instance.state, ModelState.failed);
    expect(File('${Ai.instance.modelPath}/model.tflite.part').lengthSync(), 50000);

    await Ai.instance.download();
    expect(Ai.instance.state, ModelState.ready);
    expect(server.ranges, contains('bytes=50000-'));
    expect(File('${Ai.instance.modelPath}/model.tflite').readAsBytesSync(), model);
  });

  test('a file that does not check out is thrown away', () async {
    Ai.files = files(modelSum: '0' * 64);
    await Ai.init(dir: dir);
    await Ai.instance.setOn(true);
    expect(Ai.instance.state, ModelState.failed);
    expect(File('${Ai.instance.modelPath}/model.tflite').existsSync(), isFalse);
    expect(File('${Ai.instance.modelPath}/model.tflite.part').existsSync(), isFalse);
  });

  test('a phone that cannot run it downloads nothing', () async {
    supported = false;
    await Ai.init(dir: dir);
    await Ai.instance.setOn(true);
    expect(Ai.instance.state, ModelState.unsupported);
    expect(server.ranges, isEmpty);
  });

  test('turned off: no suggestions; removed: the files go', () async {
    await Ai.init(dir: dir);
    await Ai.instance.setOn(true);
    await Ai.instance.setOn(false);
    expect(Ai.instance.ready, isFalse);
    expect(await Feelings.get(), isNull);
    expect(Ai.instance.downloaded, isTrue);

    await Ai.instance.remove();
    expect(Ai.instance.downloaded, isFalse);
    expect(Ai.instance.state, ModelState.none);
  });

  test('the quick note does not download', () async {
    File('${dir.path}/state.json').writeAsStringSync('{"on":true}');
    await Ai.init(dir: dir, download: false);
    await Ai.instance.download();
    expect(server.ranges, isEmpty);
    expect(Ai.instance.ready, isFalse);
  });

  group('suggestions', () {
    setUp(() async {
      await Ai.init(dir: dir);
      await Ai.instance.setOn(true);
    });

    test('an entry worded like a word\'s examples gets that word', () async {
      final f = (await Feelings.get())!;
      expect((await f.suggest('So proud of what I achieved')).first, 'Proud');
      expect((await f.suggest('A cosy night in, warm and snug at home')).first, 'Cosy');
    });

    test('too short to tell: nothing', () async {
      final f = (await Feelings.get())!;
      expect(await f.suggest('so proud'), isEmpty);
    });

    test('a long entry is read from its end', () async {
      final f = (await Feelings.get())!;
      final long = '${List.filled(200, 'word').join(' ')} So proud of what I achieved';
      final ids = f.ids(long);
      expect(ids.length, 128);
      expect(ids.first, 101);
      expect(ids.last, 102);
      final end = WordPiece.parse(File('test/fixtures/ai/e5-small-vocab.txt').readAsStringSync()).pieces('So proud of what I achieved');
      expect(ids.sublist(ids.length - 1 - end.length, ids.length - 1), end);
    });

    test('Suggestions offers them until on the entry or waved away', () async {
      final s = Suggestions();
      final e = Entry(id: 'e', date: FuzzyDate.of(DateTime(2026)), written: DateTime(2026), text: 'So proud of what I achieved');
      expect(await s.feel(e.text, e), isTrue);
      expect(await s.feel(e.text, e), isFalse, reason: 'the same text is not read again');
      expect(s.feelings(e).first, 'Proud');

      e.feeling = Suggestions.withWord(e.feeling, 'Proud');
      expect(e.feeling!.words, ['Proud']);
      expect(s.feelings(e), isNot(contains('Proud')));

      s.feelingChanged(e.feeling, null);
      e.feeling = null;
      expect(s.feelings(e), isNot(contains('Proud')));
    });
  });

  test('choose: only when it reads nearer a feeling than plain', () {
    expect(Feelings.choose({'Proud': .80, 'Tired': .70}, .81), isEmpty);
    expect(Feelings.choose({'Proud': .80, 'Tired': .70}, .75), ['Proud']);
    expect(Feelings.choose({'Proud': .80, 'Tired': .79, 'Calm': .785}, .75), ['Proud', 'Tired']);
  });

  test('withWord keeps your spot and the most words', () {
    expect(Suggestions.withWord(null, 'Calm').words, ['Calm']);
    final f = Suggestions.withWord(const Feeling(.1, .2, ['A', 'B', 'C']), 'Calm');
    expect((f.x, f.y), (.1, .2));
    expect(f.words.length, Feeling.maxWords);
  });
}
