import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'feelings.dart';

/// A file a model needs, and how to tell it's the right one.
class ModelFile {
  const ModelFile(this.name, this.url, this.bytes, this.sha256);

  final String name;
  final String url;
  final int bytes;
  final String sha256;
}

const _release = 'https://github.com/amaan-0331/me-diary/releases/download/models-feelings-1';

/// The feelings model: e5-small-v2 (intfloat, MIT), converted to LiteRT with
/// 8-bit weights by tool/ai/convert.py, and its vocabulary. Published as the
/// "models-feelings-1" release, which the app's updater doesn't read.
const feelingsFiles = [
  ModelFile('model.tflite', '$_release/feelings-e5-small-int8.tflite', 36146824, 'a96ef11f53250f34e743c0b3ff399c476a8c46fd614dc903e9751e042edfc954'),
  ModelFile('vocab.txt', '$_release/e5-small-vocab.txt', 231508, '07eced375cec144d27c900241f3e339478dec958f92fddbc551f295c992038a3'),
];

const _modelDir = 'feelings-1';

enum ModelState {
  /// Not on this phone.
  none,
  downloading,

  /// Downloaded; working out the feeling words' examples, once.
  preparing,
  ready,

  /// The download stopped (no connection, say). It carries on when asked.
  failed,

  /// This phone can't run it (no LiteRT for its processor).
  unsupported,
}

/// AI on this phone: whether you've turned it on, and the model it
/// downloads. Kept per phone, beside the diary but not in it, so it's never
/// backed up or shared, and another phone asks again.
///
/// The app and the quick note each have one (they're separate engines);
/// only the app downloads.
class Ai extends ChangeNotifier {
  Ai._();

  static Ai instance = Ai._();

  /// What it downloads; other files in tests.
  @visibleForTesting
  static List<ModelFile> files = feelingsFiles;

  /// Where it keeps its state and models; null until [init] (and in tests
  /// that don't set it up), when AI is simply off.
  Directory? _dir;
  bool _canDownload = false;

  bool? _on;
  bool _bannerHidden = false;
  bool _unsupported = false;

  ModelState state = ModelState.none;

  /// 0 to 1, while [ModelState.downloading].
  double progress = 0;

  /// Reads what this phone said before, and carries on a download that
  /// stopped. [download] is false in the quick note.
  static Future<void> init({Directory? dir, bool download = true}) async {
    final ai = instance;
    try {
      ai._dir = dir ?? Directory('${(await getApplicationSupportDirectory()).path}/ai');
      ai._canDownload = download;
      ai._read();
      ai._check();
      ai.notifyListeners();
      if (ai._on == true && ai.state != ModelState.ready && ai.state != ModelState.unsupported && download) unawaited(ai.download());
    } catch (e) {
      debugPrint('AI: $e');
    }
  }

  @visibleForTesting
  static void reset() {
    instance = Ai._();
    files = feelingsFiles;
    Feelings.forget();
  }

  /// Null until you've said yes or no.
  bool? get on => _on;

  /// The home screen's invitation: until you answer it or close it.
  bool get showBanner => _dir != null && _on == null && !_bannerHidden;

  /// Feeling suggestions can run.
  bool get ready => _on == true && state == ModelState.ready;

  /// Some of the model is on this phone (all of it, or a download that
  /// stopped), taking room.
  bool get downloaded {
    if (_dir == null) return false;
    final dir = Directory(modelPath);
    return dir.existsSync() && dir.listSync().isNotEmpty;
  }

  /// What the download comes to.
  static int get downloadBytes => files.fold(0, (a, f) => a + f.bytes);

  String get modelPath => '${_dir!.path}/$_modelDir';

  File _file(String name) => File('$modelPath/$name');

  File get _stateFile => File('${_dir!.path}/state.json');

  void _read() {
    try {
      final j = jsonDecode(_stateFile.readAsStringSync()) as Map;
      _on = j['on'] as bool?;
      _bannerHidden = j['bannerHidden'] == true;
      _unsupported = j['unsupported'] == true;
    } catch (_) {
      // Never asked on this phone.
    }
  }

  Future<void> _write() async {
    final dir = _dir;
    if (dir == null) return;
    await dir.create(recursive: true);
    final tmp = File('${_stateFile.path}.tmp');
    await tmp.writeAsString(jsonEncode({'on': ?_on, if (_bannerHidden) 'bannerHidden': true, if (_unsupported) 'unsupported': true}));
    await tmp.rename(_stateFile.path);
  }

  /// Whether the files are all there (they were checked as they came).
  void _check() {
    if (_unsupported) {
      state = ModelState.unsupported;
    } else if (files.every((f) => _file(f.name).existsSync() && _file(f.name).lengthSync() == f.bytes)) {
      state = ModelState.ready;
    } else {
      state = ModelState.none;
    }
  }

  Future<void> hideBanner() async {
    _bannerHidden = true;
    notifyListeners();
    await _write();
  }

  /// Yes: download the model if it isn't here. No: stop using it (and stop
  /// downloading); it stays on the phone until [remove].
  Future<void> setOn(bool on) async {
    _on = on;
    if (!on) _cancel = true;
    notifyListeners();
    await _write();
    if (on && state != ModelState.ready && state != ModelState.unsupported) await download();
  }

  /// Off, and the model gone from the phone.
  Future<void> remove() async {
    _on = false;
    _cancel = true;
    Feelings.forget();
    try {
      final dir = Directory(modelPath);
      if (dir.existsSync()) await dir.delete(recursive: true);
    } catch (e) {
      debugPrint('AI: $e');
    }
    _check();
    notifyListeners();
    await _write();
  }

  Future<void>? _downloading;
  bool _cancel = false;

  /// Fetches what's missing (carrying on a part already fetched), checks
  /// each file, then gets the model ready. Safe to call again: a second call
  /// waits for the first.
  Future<void> download() => _downloading ??= _download().whenComplete(() => _downloading = null);

  Future<void> _download() async {
    if (_dir == null || !_canDownload) return;
    _cancel = false;
    state = ModelState.downloading;
    progress = 0;
    notifyListeners();
    final http = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20)
      ..userAgent = 'Me diary';
    try {
      if (!await Feelings.supported()) throw FeelingsUnsupported();
      await Directory(modelPath).create(recursive: true);
      final total = downloadBytes;
      var done = 0;
      for (final f in files) {
        final out = _file(f.name);
        if (out.existsSync() && out.lengthSync() == f.bytes) {
          done += f.bytes;
          continue;
        }
        final got = await _fetch(http, f, out, (n) {
          final p = (done + n) / total;
          if (p - progress >= .005 || p >= 1) {
            progress = p;
            notifyListeners();
          }
        });
        if (!got) return; // Turned off meanwhile.
        done += f.bytes;
      }
      state = ModelState.preparing;
      notifyListeners();
      await Feelings.prepare();
      state = ModelState.ready;
    } on FeelingsUnsupported {
      _unsupported = true;
      state = ModelState.unsupported;
      await _write();
    } catch (e) {
      debugPrint('AI: download: $e');
      state = ModelState.failed;
    } finally {
      http.close(force: true);
      if (_cancel && state == ModelState.downloading) state = ModelState.none;
      notifyListeners();
    }
  }

  /// One file, into [out]: false if turned off meanwhile.
  Future<bool> _fetch(HttpClient http, ModelFile f, File out, void Function(int) onBytes) async {
    final part = File('${out.path}.part');
    var have = part.existsSync() ? part.lengthSync() : 0;
    if (have >= f.bytes) {
      await part.delete();
      have = 0;
    }
    final req = await http.getUrl(Uri.parse(f.url));
    if (have > 0) req.headers.set(HttpHeaders.rangeHeader, 'bytes=$have-');
    final res = await req.close();
    if (res.statusCode == HttpStatus.ok) {
      // The whole file again: start over.
      have = 0;
    } else if (res.statusCode != HttpStatus.partialContent) {
      throw HttpException('HTTP ${res.statusCode}', uri: Uri.parse(f.url));
    }
    final sink = part.openWrite(mode: have > 0 ? FileMode.append : FileMode.write);
    try {
      // A connection that goes quiet is a dropped one: stop, to carry on later.
      await for (final chunk in res.timeout(const Duration(seconds: 30))) {
        if (_cancel) return false;
        sink.add(chunk);
        have += chunk.length;
        onBytes(have);
      }
    } finally {
      await sink.close();
    }
    if (have != f.bytes) throw HttpException('Got $have of ${f.bytes} bytes', uri: Uri.parse(f.url));
    final path = part.path;
    final sum = await Isolate.run(() => _sha256(path));
    if (sum != f.sha256) {
      await part.delete();
      throw HttpException('${f.name} did not check out', uri: Uri.parse(f.url));
    }
    await part.rename(out.path);
    return true;
  }
}

Future<String> _sha256(String path) async => (await sha256.bind(File(path).openRead()).first).toString();
