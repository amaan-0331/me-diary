import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../../telemetry/telemetry.dart';
import 'ai.dart' show ModelState;
import 'download.dart';
import 'talk_engine.dart';
import 'talk_models.dart';

/// Talk it through on this phone: the model you chose, its download, and
/// what the phone can run. Kept beside the feelings model (ai/), never in
/// the diary or its backups.
///
/// One chat model is kept at a time: choosing another downloads it, and the
/// old one goes once the new one is here.
class TalkAi extends ChangeNotifier {
  TalkAi._();

  static TalkAi instance = TalkAi._();

  /// What can be chosen (other models in tests).
  static List<TalkModel> models = talkModels;

  @visibleForTesting
  static void reset() {
    instance = TalkAi._();
    models = talkModels;
  }

  Directory? _dir;

  /// The model you chose, here or on its way.
  String? _chosen;

  /// The one before, kept until the new one is ready.
  String? _previous;

  ModelState state = ModelState.none;
  double progress = 0;
  Device? device;

  /// Speed details under each reply (where it ran, tokens a second): off
  /// unless you turn them on, on this phone.
  bool details = false;

  Future<void> setDetails(bool on) async {
    details = on;
    notifyListeners();
    await _write();
  }

  static Future<void> init({Directory? dir, Device? device}) async {
    final t = instance;
    try {
      t._dir = dir ?? Directory('${(await getApplicationSupportDirectory()).path}/ai');
      t._read();
      t._check();
      t.device = device ?? await TalkEngine.device();
      t.notifyListeners();
      // A download that stopped (the app closed, say) carries on.
      if (t._chosen != null && t.state == ModelState.none && dir == null) unawaited(t.download());
    } catch (e) {
      debugPrint('Talk: $e');
    }
  }

  /// Asks the phone again: free room changes.
  Future<void> refreshDevice() async {
    final d = await TalkEngine.device();
    if (d != null) {
      device = d;
      notifyListeners();
    }
  }

  TalkModel? get chosen => _chosenModel(_chosen);

  TalkModel? _chosenModel(String? id) {
    for (final m in models) {
      if (m.id == id) return m;
    }
    return null;
  }

  /// A model is here and can talk.
  bool get ready => chosen != null && state == ModelState.ready;

  /// This phone can run at least one model (or we can't tell).
  bool get possible => device == null || models.any((m) => fitOf(m, device!, here: true) != Fit.no);

  bool here(TalkModel m) {
    final f = _file(m);
    return f != null && f.existsSync() && f.lengthSync() == m.bytes;
  }

  Fit? fit(TalkModel m) => device == null ? null : fitOf(m, device!, here: here(m));

  String get _root => '${_dir!.path}/talk';

  File? _file(TalkModel m) => _dir == null ? null : File('$_root/${m.id}/${m.file.name}');

  /// Where the chosen model is, for the native side.
  String? get modelPath => chosen == null ? null : _file(chosen!)!.path;

  File get _stateFile => File('${_dir!.path}/talk.json');

  void _read() {
    try {
      final j = jsonDecode(_stateFile.readAsStringSync()) as Map;
      _chosen = j['chosen'] as String?;
      _previous = j['previous'] as String?;
      details = j['details'] == true;
    } catch (_) {
      // Never chosen on this phone.
    }
  }

  Future<void> _write() async {
    final dir = _dir;
    if (dir == null) return;
    await dir.create(recursive: true);
    final tmp = File('${_stateFile.path}.tmp');
    await tmp.writeAsString(jsonEncode({'chosen': ?_chosen, 'previous': ?_previous, if (details) 'details': true}));
    await tmp.rename(_stateFile.path);
  }

  void _check() {
    final m = chosen;
    state = m != null && here(m) ? ModelState.ready : ModelState.none;
  }

  /// Chooses [m] and fetches it. The model before stays usable until it's
  /// here.
  Future<void> choose(TalkModel m) async {
    if (_chosen == m.id && state != ModelState.failed && state != ModelState.none) return;
    if (_chosen != m.id) {
      _cancel = true;
      await _downloading;
      if (ready) _previous = _chosen;
      _chosen = m.id;
    }
    _check();
    notifyListeners();
    await _write();
    if (state != ModelState.ready) await download();
  }

  /// The model in use while a new one downloads: the one before, if it's
  /// still here.
  TalkModel? get usable {
    if (ready) return chosen;
    final p = _chosenModel(_previous);
    return p != null && here(p) ? p : null;
  }

  String? get usablePath => usable == null ? null : _file(usable!)!.path;

  /// Stops a download: back to the model you had, if there was one. What
  /// came so far is kept, to carry on if you choose it again.
  Future<void> stopDownload() async {
    _cancel = true;
    await _downloading;
    final p = _chosenModel(_previous);
    if (p != null && here(p)) {
      _chosen = p.id;
      _previous = null;
    } else {
      _chosen = null;
    }
    _check();
    notifyListeners();
    await _write();
  }

  /// No model: the download stops and every chat model goes.
  Future<void> remove() async {
    _cancel = true;
    await _downloading;
    _chosen = null;
    _previous = null;
    try {
      final d = Directory(_root);
      if (d.existsSync()) await d.delete(recursive: true);
    } catch (e) {
      debugPrint('Talk: $e');
    }
    await TalkEngine.idle();
    _check();
    notifyListeners();
    await _write();
  }

  Future<void> _dropOthers() async {
    _previous = null;
    await _write();
    final root = Directory(_root);
    if (!root.existsSync()) return;
    for (final d in root.listSync().whereType<Directory>()) {
      if (!d.path.endsWith('/$_chosen')) {
        try {
          await d.delete(recursive: true);
        } catch (_) {}
      }
    }
  }

  Future<void>? _downloading;
  bool _cancel = false;

  Future<void> download() => _downloading ??= _download().whenComplete(() => _downloading = null);

  Future<void> _download() async {
    final m = chosen;
    if (_dir == null || m == null) return;
    _cancel = false;
    state = ModelState.downloading;
    progress = 0;
    notifyListeners();
    final http = modelClient();
    final start = DateTime.now();
    try {
      final out = _file(m)!;
      await out.parent.create(recursive: true);
      final got = await fetchModelFile(
        http,
        m.file,
        out,
        cancelled: () => _cancel,
        onBytes: (n) {
          final p = n / m.bytes;
          if (p - progress >= .002 || p >= 1) {
            progress = p;
            notifyListeners();
          }
        },
      );
      if (got) {
        state = ModelState.ready;
        reportDownload(m.id, m.bytes, start);
        await _dropOthers();
      }
    } catch (e, st) {
      debugPrint('Talk: download: $e');
      state = ModelState.failed;
      Telemetry.error(e, st, where: 'talk.download', tags: {'model': m.id}, level: Telemetry.isNetwork(e) ? SentryLevel.warning : SentryLevel.error);
    } finally {
      http.close(force: true);
      if (_cancel && state == ModelState.downloading) state = ModelState.none;
      notifyListeners();
    }
  }
}
