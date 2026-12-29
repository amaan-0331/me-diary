import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_scene/scene.dart' show Scene;
import 'package:path_provider/path_provider.dart';

import '../../telemetry/telemetry.dart';

/// Settings: the valley instead of the tabs. Off until someone asks for it.
const valleyKey = 'valley';

/// Settings: they've been in the valley, so picking it again needs no
/// introduction.
const valleySeenKey = 'valleySeen';

/// Settings: the valley's light, an [Hour] name; not set follows the day.
const valleyLightKey = 'valleyLight';

enum ValleyState { off, starting, ready, unsupported, crashed }

/// Whether this phone can draw the valley, and a way back when it can't. The
/// first seconds are counted on disk: if the app dies in them twice running,
/// the diary opens in its plain pages again, so nobody is ever locked out.
class ValleyGate {
  static final state = ValueNotifier(ValleyState.off);

  static File? _strikes;
  static Timer? _well;

  /// For tests: a stand-in for starting the graphics.
  @visibleForTesting
  static Future<void> Function()? starter;

  static bool _starting = false;

  /// Gets the graphics ready. Safe to call again.
  static Future<void> start() async {
    if (_starting || state.value == ValleyState.ready) return;
    _starting = true;
    state.value = ValleyState.starting;
    final took = Stopwatch()..start();
    try {
      if (starter == null) {
        _strikes = File('${(await getApplicationSupportDirectory()).path}/valley.starting');
        final before = _strikes!.existsSync() ? int.tryParse(_strikes!.readAsStringSync()) ?? 0 : 0;
        if (before >= 2) {
          state.value = ValleyState.crashed;
          return;
        }
        _strikes!.writeAsStringSync('${before + 1}', flush: true);
      }
      await (starter ?? Scene.initializeStaticResources)();
      state.value = ValleyState.ready;
      Telemetry.timing('valley.start', took.elapsedMilliseconds);
    } catch (e, st) {
      // An older phone, or graphics it can't use: not a crash.
      state.value = ValleyState.unsupported;
      steady();
      Telemetry.error(e, st, where: 'valley.start');
    } finally {
      _starting = false;
    }
  }

  /// The valley is on screen: a few seconds of that and it's fine here.
  static void drawn() => _well ??= Timer(const Duration(seconds: 4), steady);

  /// Nothing went wrong, or you left before anything could.
  static void steady() {
    _well?.cancel();
    try {
      final f = _strikes;
      if (f != null && f.existsSync()) f.deleteSync();
    } catch (_) {}
  }

  /// Try once more, from Settings.
  static Future<void> again() async {
    // Not started yet this time: the strikes from before still count.
    if (starter == null) _strikes ??= File('${(await getApplicationSupportDirectory()).path}/valley.starting');
    steady();
    _well = null;
    state.value = ValleyState.off;
    return start();
  }
}
