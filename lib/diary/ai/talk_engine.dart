import 'dart:async';

import 'package:flutter/services.dart';

import 'talk_models.dart';
import 'talks.dart';

/// The chat model on this phone (android/.../Talk.kt): load it, start or
/// carry on a talk, and get a reply word by word.
abstract final class TalkEngine {
  static const _channel = MethodChannel('me/talk');
  static const _words = EventChannel('me/talk/words');

  static Stream<Map>? _events;
  static var _next = 0;

  /// Every reply's pieces, from the one stream the native side keeps.
  static Stream<Map> get _all => _events ??= _words.receiveBroadcastStream().map((e) => e as Map).asBroadcastStream();

  /// What this phone has; null where there's no native side (tests, other
  /// platforms).
  static Future<Device?> device() async {
    try {
      final m = await _channel.invokeMapMethod<String, Object?>('device');
      return m == null ? null : Device.fromMap(m);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// Loads the model at [path], if it isn't already: on the phone's graphics
  /// chip where it can, with [mtp] (Gemma's drafter, for quicker writing)
  /// there. Says where it runs and how long it took.
  static Future<Loaded> load(String path, {bool mtp = false}) async {
    final r = await _channel.invokeMapMethod<String, Object?>('load', {'path': path, 'mtp': mtp});
    return Loaded.fromMap(r ?? const {});
  }

  /// A file's SHA-256 by the phone itself; null where there's no native
  /// side (tests).
  static Future<String?> sha256(String path) async {
    try {
      return await _channel.invokeMethod<String>('sha256', {'path': path});
    } on MissingPluginException {
      return null;
    }
  }

  /// A fresh talk with [system] as its instructions and [history] (role
  /// "user" or "model", and text) as what's been said.
  static Future<void> start(String system, List<(String, String)> history) => _channel.invokeMethod('start', {
    'system': system,
    'history': [
      for (final (r, t) in history) {'role': r, 'text': t},
    ],
  });

  /// Sends [text]; the reply comes as it's written, a piece at a time.
  /// Stopped replies just end. [onStats] hears how it was written (and how
  /// full the talk's window is) once it's done.
  static Stream<String> send(String text, {void Function(ReplyStats stats)? onStats}) {
    final id = ++_next;
    final out = StreamController<String>();
    late final StreamSubscription<Map> sub;
    sub = _all.where((e) => e['id'] == id).listen((e) {
      if (e['delta'] case final String d) out.add(d);
      if (e['error'] case final String err) {
        out.addError(TalkFailed(err));
        sub.cancel();
        out.close();
      } else if (e['done'] == true) {
        onStats?.call(ReplyStats.fromMap(e));
        sub.cancel();
        out.close();
      }
    });
    out.onCancel = () => sub.cancel();
    _channel.invokeMethod('send', {'id': id, 'text': text}).catchError((Object e) {
      out.addError(TalkFailed('$e'));
      out.close();
    });
    return out.stream;
  }

  static Future<void> stop() => _channel.invokeMethod('stop');

  /// You've left the talk: the model is let go in a minute.
  static Future<void> idle() async {
    try {
      await _channel.invokeMethod('idle');
    } on MissingPluginException {
      // Tests.
    }
  }

  static Future<bool> dial(String number) async => await _channel.invokeMethod<bool>('dial', {'number': number.replaceAll(' ', '')}) ?? false;

  static Future<bool> web(String url) async => await _channel.invokeMethod<bool>('web', {'url': url}) ?? false;
}

/// Where the model runs, and how long it took to load (0: it already was).
class Loaded {
  const Loaded({this.mode = 'cpu', this.threads = 0, this.ms = 0});

  final String mode;
  final int threads;
  final int ms;

  factory Loaded.fromMap(Map m) =>
      Loaded(mode: m['mode'] as String? ?? m['on'] as String? ?? 'cpu', threads: (m['threads'] as num?)?.toInt() ?? 0, ms: (m['ms'] as num?)?.toInt() ?? 0);
}

class TalkFailed implements Exception {
  TalkFailed(this.message);

  final String message;

  @override
  String toString() => 'TalkFailed: $message';
}
