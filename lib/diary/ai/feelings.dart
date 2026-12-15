import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'ai.dart';
import 'feeling_examples.dart';
import 'wordpiece.dart';

/// The phone can't run the model (no LiteRT for its processor).
class FeelingsUnsupported implements Exception {}

/// Feeling suggestions on this phone: how an entry reads, compared with a
/// few diary lines for each feeling word (feeling_examples.dart).
///
/// The model (Ai.kt, e5-small) turns text into a point in "meaning space";
/// an entry gets the words whose example lines land nearest it, unless it
/// sits nearer plain, feeling-free lines. Thresholds were set on diary
/// sentences with tool/ai/evaluate.py.
class Feelings {
  Feelings._(this._tok, this._model, this._examples, this._plain);

  static const _channel = MethodChannel('me/ai');

  final WordPiece _tok;
  final String _model;

  /// Each word's example vectors, and the plain lines'.
  final Map<String, List<Float32List>> _examples;
  final List<Float32List> _plain;

  /// How much nearer a feeling than plain lines an entry must be.
  static const margin = 0.0;

  /// How close the runner-up must be to the best word to be offered too.
  static const runnerUp = 0.02;

  /// Under this many words there's nothing to read yet.
  static const minWords = 3;

  static Future<Feelings>? _loading;

  /// The model, once it's on the phone and turned on; null otherwise or if
  /// it won't load.
  static Future<Feelings?> get() async {
    if (!Ai.instance.ready) return null;
    try {
      return await (_loading ??= _load());
    } catch (e) {
      debugPrint('Feelings: $e');
      _loading = null;
      return null;
    }
  }

  /// Loads it right after the download, so the first suggestion is quick:
  /// works out the examples' vectors once (a few seconds) and keeps them.
  static Future<void> prepare() async {
    _loading = null;
    await (_loading = _load());
  }

  /// Whether this phone can run it, asked before downloading it.
  static Future<bool> supported() async {
    try {
      return await _channel.invokeMethod<bool>('supported') ?? true;
    } on MissingPluginException {
      return true;
    }
  }

  /// After the model is removed.
  static void forget() => _loading = null;

  static String get _query => 'query:';

  static Future<Feelings> _load() async {
    final dir = Ai.instance.modelPath;
    final tok = WordPiece.parse(await File('$dir/vocab.txt').readAsString());
    final model = '$dir/model.tflite';
    final words = feelingExamples.keys.toList();
    final texts = [for (final w in words) ...feelingExamples[w]!, ...plainExamples];
    // Worked out once per set of examples; a change to them works them out again.
    final key = sha1.convert(utf8.encode([model, ...texts].join('\n'))).toString().substring(0, 12);
    final cache = File('$dir/examples-$key.bin');
    Float32List all;
    if (cache.existsSync() && cache.lengthSync() == texts.length * _dims * 4) {
      all = (await cache.readAsBytes()).buffer.asFloat32List();
    } else {
      final vectors = await _embed(model, [for (final t in texts) tok.encode('$_query $t')]);
      all = Float32List(texts.length * _dims);
      for (var i = 0; i < vectors.length; i++) {
        all.setRange(i * _dims, (i + 1) * _dims, vectors[i]);
      }
      final tmp = File('${cache.path}.tmp');
      await tmp.writeAsBytes(all.buffer.asUint8List(), flush: true);
      await tmp.rename(cache.path);
    }
    Float32List at(int i) => Float32List.sublistView(all, i * _dims, (i + 1) * _dims);
    var i = 0;
    final examples = {
      for (final w in words) w: [for (var k = 0; k < feelingExamples[w]!.length; k++) at(i++)],
    };
    final plain = [for (var k = 0; k < plainExamples.length; k++) at(i++)];
    return Feelings._(tok, model, examples, plain);
  }

  static const _dims = 384;

  static Future<List<Float32List>> _embed(String model, List<List<int>> ids) async {
    try {
      final out = await _channel.invokeListMethod<Object?>('embed', {
        'model': model,
        'ids': [for (final i in ids) Int32List.fromList(i)],
      });
      return [for (final v in out!) v! as Float32List];
    } on PlatformException catch (e) {
      if (e.code == 'unsupported') throw FeelingsUnsupported();
      rethrow;
    }
  }

  /// [text]'s ids for the model: the end of it when it's long, since that's
  /// what's being written.
  List<int> ids(String text) {
    final q = _tok.pieces(_query);
    final words = _tok.pieces(text);
    final room = 128 - 2 - q.length;
    return [_tok.cls, ...q, ...(words.length > room ? words.sublist(words.length - room) : words), _tok.sep];
  }

  /// Up to two feeling words for how [text] reads, best first: none when
  /// it's too short to tell or reads plain.
  Future<List<String>> suggest(String text) async {
    if (RegExp(r'[\p{L}\p{N}]+', unicode: true).allMatches(text).length < minWords) return const [];
    final v = (await _embed(_model, [ids(text)])).single;
    double near(List<Float32List> xs) => xs.fold(-1, (best, x) => _dot(x, v) > best ? _dot(x, v) : best);
    return choose({for (final e in _examples.entries) e.key: near(e.value)}, near(_plain));
  }

  /// The words to offer, from how near each word's examples and the plain
  /// lines are.
  @visibleForTesting
  static List<String> choose(Map<String, double> words, double plain) {
    final ranked = words.keys.toList()..sort((a, b) => words[b]!.compareTo(words[a]!));
    final best = words[ranked.first]!;
    if (best - plain <= margin) return const [];
    return [ranked.first, if (ranked.length > 1 && best - words[ranked[1]]! <= runnerUp) ranked[1]];
  }

  static double _dot(Float32List a, Float32List b) {
    var s = 0.0;
    for (var i = 0; i < a.length; i++) {
      s += a[i] * b[i];
    }
    return s;
  }
}
