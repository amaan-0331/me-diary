// Times the valley, frame by frame, driven by real touches:
//
//   flutter build apk --release --target-platform android-arm64 -t tool/valley_bench.dart
//
// Only the valley's own screen, over a made-up diary in memory: no backup, no
// reports, nothing saved. `adb push` a file called "parts" into the app's own
// files folder to run only some of small, big, still, air, intro, look, tune,
// leaks and life (the 2D page) (each about a minute). Build it under another application id before putting
// it on a phone with a real diary. Results go to the log as "BENCH ..." lines.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show FramePhase, FrameTiming;

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_scene/scene.dart' show AntiAliasingMode, Scene, SceneView;
import 'package:material_ui/material_ui.dart';
import 'package:me_diary/diary/lines/engine.dart';
import 'package:me_diary/diary/lines/lines_page.dart';
import 'package:me_diary/diary/model.dart';
import 'package:me_diary/diary/store.dart';
import 'package:me_diary/diary/theme.dart';
import 'package:me_diary/diary/valley/land.dart';
import 'package:me_diary/diary/valley/on.dart';
import 'package:me_diary/diary/valley/valley_intro.dart';
import 'package:me_diary/diary/valley/valley_page.dart';
import 'package:path_provider/path_provider.dart';


void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const _Bench());
}

Future<DiaryStore> _diary(int many, Hour light, [String? sky]) async {
  final s = sampleValley(), now = DateTime.now(), ids = [for (final p in s.people) if (!p.isYou) p.id];
  if (many > 0) {
    final json = s.toJson();
    final more = [
      for (var i = 0; i < many; i++)
        Entry(
          id: 'm$i',
          date: FuzzyDate.of(now.subtract(Duration(days: 3 + i * 2))),
          written: now,
          text: 'An ordinary day, number $i. Tea, the long way home, a phone call.',
          people: [if (i % 3 != 0) ids[i % ids.length]],
          weather: sky == null ? null : EntryWeather(tempC: 14, condition: sky),
          feeling: Feeling(((i * 37) % 200) / 100 - 1, ((i * 61) % 200) / 100 - 1),
        )..big = i % 90 == 0 ? Big.values[i ~/ 90 % Big.values.length] : null,
    ];
    final dir = Directory.systemTemp.createTempSync('bench');
    File('${dir.path}/diary.json').writeAsStringSync(jsonEncode({...json, 'entries': [...json['entries']! as List, for (final e in more) e.toJson()]}));
    final big = DiaryStore(dir, saves: false), w = Stopwatch()..start();
    await big.load();
    debugPrint('BENCH loaded ${big.entries.length} in ${w.elapsedMilliseconds} ms');
    dir.deleteSync(recursive: true);
    return big..settings[valleyLightKey] = light.name;
  }
  return s..settings[valleyLightKey] = light.name;
}

class _Bench extends StatefulWidget {
  const _Bench();

  @override
  State<_Bench> createState() => _BenchState();
}

class _BenchState extends State<_Bench> {
  final _nav = GlobalKey<NavigatorState>();
  final _frames = <FrameTiming>[];
  DiaryStore? _store;
  late final _made = sampleValley();
  var _run = 0;
  bool _flat = false;
  String _doing = 'Getting ready…';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addTimingsCallback(_frames.addAll);
    // Added after the framework's own, so it hears each frame once painted.
    WidgetsBinding.instance.addPersistentFrameCallback((t) => _land.add((t.inMicroseconds, _held)));
    WidgetsBinding.instance.addPostFrameCallback((_) => _all());
  }

  @override
  Widget build(BuildContext context) {
    final s = _store;
    if (_doing == 'intro') return DiaryScope(store: _made, child: MaterialApp(theme: diaryTheme(), onGenerateRoute: (_) => diaryRoute((_) => const ValleyIntro())));
    if (s == null) {
      return MaterialApp(theme: diaryTheme(), home: Scaffold(body: Center(child: Padding(padding: const EdgeInsets.all(32), child: Text(_doing, textAlign: TextAlign.center, style: Txt.serif(22))))));
    }
    return DiaryScope(
      key: ValueKey(_run),
      store: s,
      child: MaterialApp(navigatorKey: _nav, debugShowCheckedModeBanner: false, theme: diaryTheme(), onGenerateRoute: (_) => diaryRoute((_) => _flat ? const Scaffold(body: LinesPage()) : const ValleyPage(), name: '/diary')),
    );
  }

  Future<void> _wait(num ms) => Future<void>.delayed(Duration(milliseconds: ms.round()));

  void _say(String s) => debugPrint('BENCH $s');

  /// Runs [f] and says how its frames went. The engine hands timings over
  /// about once a second, so there's a pause either side.
  Future<void> _time(String name, Future<void> Function() f, {num rest = 1300}) async {
    await _wait(1200);
    _frames.clear();
    _land.clear();
    await f();
    await _wait(rest);
    if (!mounted) return;
    final hz = View.of(context).display.refreshRate, period = 1e6 / hz;
    final l = [..._frames];
    if (l.isEmpty) return _say('$name: no frames');
    var late = 0, slots = 0, worst = 0.0, busy = 0.0;
    for (var i = 1; i < l.length; i++) {
      final d = (l[i].timestampInMicroseconds(FramePhase.vsyncStart) - l[i - 1].timestampInMicroseconds(FramePhase.vsyncStart)).toDouble();
      // A gap with nothing slow either side is standing still, not late.
      bool slow(FrameTiming t) => math.max(t.buildDuration.inMicroseconds, t.rasterDuration.inMicroseconds) > period * .8;
      if (d > 1.5 * period && !slow(l[i]) && !slow(l[i - 1])) continue;
      final n = math.max(1, (d / period).round());
      slots += n;
      late += n - 1;
      busy += d;
      worst = math.max(worst, d / 1000);
    }
    String of(int Function(FrameTiming) g) {
      final v = [for (final t in l) g(t) / 1000]..sort();
      String at(double k) => v[((v.length - 1) * k).round()].toStringAsFixed(1);
      return '${at(.5)}/${at(.9)}/${at(.99)}/${v.last.toStringAsFixed(1)}';
    }

    _say('$name: ${l.length} frames, ${(busy == 0 ? 0 : slots == 0 ? 0 : (slots - late) / busy * 1e6).toStringAsFixed(0)} fps of ${hz.round()}, land ${_landed()}, late ${slots == 0 ? 0 : (late * 100 / slots).toStringAsFixed(1)}%, longest ${worst.toStringAsFixed(0)} ms | build ${of((t) => t.buildDuration.inMicroseconds)} | raster ${of((t) => t.rasterDuration.inMicroseconds)} | sharpness ${_scene?.renderScale} | rss ${ProcessInfo.currentRss >> 20}');
  }

  // Touch ---------------------------------------------------------------------

  static var _pointer = 100;
  Duration get _now => Duration(microseconds: _clock.elapsedMicroseconds);
  static final _clock = Stopwatch()..start();

  Future<void> _drag(Offset from, Offset to, int ms, {Offset? from2, Offset? to2}) async {
    final p = _pointer++, q = _pointer++, b = GestureBinding.instance, t0 = _clock.elapsedMilliseconds;
    b.handlePointerEvent(PointerDownEvent(pointer: p, position: from, timeStamp: _now));
    if (from2 != null) b.handlePointerEvent(PointerDownEvent(pointer: q, position: from2, timeStamp: _now));
    var a = from, a2 = from2;
    for (;;) {
      await _wait(8);
      final k = ((_clock.elapsedMilliseconds - t0) / ms).clamp(0.0, 1.0), n = Offset.lerp(from, to, k)!;
      b.handlePointerEvent(PointerMoveEvent(pointer: p, position: n, delta: n - a, timeStamp: _now));
      a = n;
      if (from2 != null) {
        final n2 = Offset.lerp(from2, to2, k)!;
        b.handlePointerEvent(PointerMoveEvent(pointer: q, position: n2, delta: n2 - a2!, timeStamp: _now));
        a2 = n2;
      }
      if (k >= 1) break;
    }
    b.handlePointerEvent(PointerUpEvent(pointer: p, position: to, timeStamp: _now));
    if (from2 != null) b.handlePointerEvent(PointerUpEvent(pointer: q, position: to2!, timeStamp: _now));
  }

  Future<void> _press(Offset at, [int ms = 60]) async {
    final p = _pointer++, b = GestureBinding.instance;
    b.handlePointerEvent(PointerDownEvent(pointer: p, position: at, timeStamp: _now));
    await _wait(ms);
    b.handlePointerEvent(PointerUpEvent(pointer: p, position: at, timeStamp: _now));
  }

  /// Where something is, by the words on it or its label.
  Offset? _find(String label) {
    Offset? out;
    void look(Element e) {
      final w = e.widget;
      if ((w is Text && (w.data ?? '').startsWith(label)) || (w is Semantics && w.properties.label == label)) {
        final r = e.findRenderObject();
        if (r is RenderBox && r.hasSize && r.attached) out = r.localToGlobal(r.size.center(Offset.zero));
      }
      e.visitChildren(look);
    }

    WidgetsBinding.instance.rootElement!.visitChildren(look);
    return out;
  }

  Future<void> _tap(String label, [int ms = 60]) async {
    final at = _find(label);
    if (at == null) return _say('MISSING $label');
    await _press(at, ms);
  }

  final _land = <(int, int)>[];

  /// How often the land itself was drawn anew, and the wait between two of
  /// its pictures: usual, slowest tenth, longest.
  String _landed() {
    final gaps = <double>[];
    int? last;
    for (var i = 1; i < _land.length; i++) {
      if (_land[i].$1 - _land[i - 1].$1 > 100000) last = null;
      if (_land[i].$2 != _land[i - 1].$2) continue;
      if (last != null) gaps.add((_land[i].$1 - last) / 1000);
      last = _land[i].$1;
    }
    if (gaps.isEmpty) return 'still';
    gaps.sort();
    String at(double k) => gaps[((gaps.length - 1) * k).round()].toStringAsFixed(0);
    return '${(gaps.length * 1000 / gaps.fold(0.0, (a, b) => a + b)).toStringAsFixed(0)} fps (${at(.5)}/${at(.9)}/${at(1)} ms)';
  }

  /// Frames that showed the last picture of the land again, the graphics chip
  /// not having finished with it.
  int get _held => (_store == null || _nav.currentState == null) && _doing != 'intro' ? 0 : _scene?.pacedFrameCount ?? 0;

  bool _covered(bool on) {
    var found = false;
    void look(Element e) {
      if (e.widget case AnimatedOpacity(opacity: final o, child: ColoredBox())) found = o == (on ? 1 : 0);
      e.visitChildren(look);
    }

    WidgetsBinding.instance.rootElement!.visitChildren(look);
    return found;
  }

  Scene? get _scene {
    Scene? s;
    void look(Element e) {
      if (e.widget case final SceneView v) s = v.scene;
      e.visitChildren(look);
    }

    WidgetsBinding.instance.rootElement!.visitChildren(look);
    return s;
  }

  // What's timed --------------------------------------------------------------

  Future<void> _open(DiaryStore s) async {
    setState(() {
      _store = s;
      _run++;
    });
    final w = Stopwatch()..start();
    while (!_covered(false) && w.elapsedMilliseconds < 8000) {
      await _wait(16);
    }
    _say('there in ${w.elapsedMilliseconds} ms');
    await _wait(2500);
  }

  Future<void> _close() async {
    setState(() => _store = null);
    await _wait(600);
  }

  Future<void> _all() async {
    try {
      _say('START ${Platform.operatingSystemVersion}, ${View.of(context).display.refreshRate} Hz, ${View.of(context).physicalSize}');
      final asked = File('${(await getExternalStorageDirectory())!.path}/parts');
      final parts = asked.existsSync() ? asked.readAsStringSync().trim().split(' ') : const ['small', 'big', 'tune', 'leaks'];
      final w = Stopwatch()..start();
      await ValleyGate.start();
      _say('graphics ready in ${w.elapsedMilliseconds} ms: ${ValleyGate.state.value.name}');
      for (final (name, many, hour) in const [('small', 0, Hour.dusk), ('big', 2500, Hour.night)]) {
        if (!parts.contains(name)) continue;
        final s = await _diary(many, hour);
        w.reset();
        ValleyMap.of(s);
        _say('$name layout ${w.elapsedMilliseconds} ms for ${s.entries.length}');
        await _suite(name, s);
        await _close();
      }
      if (parts.contains('life')) await _life();
      if (parts.contains('still')) await _still();
      if (parts.contains('air')) await _air();
      if (parts.contains('intro')) await _intro();
      if (parts.contains('look')) await _look();
      if (parts.contains('tune')) await _tuning();
      if (parts.contains('leaks')) await _leaks();
      _say('DONE');
      setState(() => _doing = 'All done, thank you. You can close this.');
    } catch (e, st) {
      _say('FAILED $e\n$st');
    }
  }

  Future<void> _suite(String n, DiaryStore s) async {
    final size = MediaQuery.sizeOf(context), mid = size.center(Offset.zero);
    await _time('$n open', () => _open(s));
    await _time('$n still', () => _wait(3000));
    await _time('$n step', () async {
      for (var i = 0; i < 6; i++) {
        await _tap('Earlier memory');
        await _wait(650);
      }
    });
    await _time('$n slow drag', () => _drag(mid + const Offset(0, 150), mid - const Offset(0, 150), 3000));
    await _time('$n flick', () async {
      for (var i = 0; i < 4; i++) {
        await _drag(mid + const Offset(0, 200), mid - const Offset(0, 150), 110);
        await _wait(900);
      }
    }, rest: 2500);
    await _time('$n hold', () => _tap('Later memory', 4500), rest: 2500);
    await _drag(mid + const Offset(0, 200), mid - const Offset(0, 150), 110);
    await _wait(1500);
    await _time('$n today', () => _tap('Today'), rest: 3000);
    await _time('$n rise', () => _tap('See it all'), rest: 2500);
    await _time('$n above flick', () async {
      for (var i = 0; i < 3; i++) {
        await _drag(mid + const Offset(0, 200), mid - const Offset(0, 150), 110);
        await _wait(900);
      }
    }, rest: 2500);
    await _time('$n person', () => _tap('Only memories with ${s.people.firstWhere((p) => !p.isYou && _find('Only memories with ${p.called}') != null).called}'), rest: 2500);
    await _time('$n everyone', () => _tap('Show everyone'), rest: 2500);
    await _time('$n pinch down', () => _drag(mid - const Offset(20, 20), mid - const Offset(140, 140), 500, from2: mid + const Offset(20, 20), to2: mid + const Offset(140, 140)), rest: 2000);
    await _tap('Today');
    await _wait(2500);
    await _tap('Earlier memory');
    await _wait(1000);
    await _time('$n read', () async {
      await _press(Offset(size.width * .3, size.height * .855));
      await _wait(1800);
      _nav.currentState!.maybePop();
    }, rest: 2000);
    await _time('$n find', () => _tap('Find'), rest: 2500);
    await _time('$n search', () async {
      final e = _editable();
      for (final t in ['r', 'ra', 'rai', 'rain', 'z', 'za', 'zar', 'zara']) {
        e?.updateEditingValue(TextEditingValue(text: t, selection: TextSelection.collapsed(offset: t.length)));
        await _wait(220);
      }
    });
    await _time('$n find close', () => _tap('Close'), rest: 2500);
    await _time('$n write', () async {
      await _tap('Add a memory from ${DateTime.now().year}');
      await _wait(1800);
      final e = _editable();
      const text = 'We walked along the canal until the lights came on.';
      for (var i = 1; i <= text.length; i += 2) {
        e?.updateEditingValue(TextEditingValue(text: text.substring(0, i), selection: TextSelection.collapsed(offset: i)));
        await _wait(45);
      }
      await _wait(900);
    });
    await _time('$n plant', () => _tap('Plant it'), rest: 4500);
    await _time('$n play', () async {
      await _tap('See it all');
      await _wait(1800);
      await _tap('Play your life back');
      await _wait(6000);
      await _tap('Stop here');
    }, rest: 2000);
  }

  /// The 2D page: the same touches, on a small diary and on fourteen years of one.
  Future<void> _life() async {
    _flat = true;
    for (final (n, many) in const [('life small', 0), ('life big', 2500)]) {
      final s = await _diary(many, Hour.dusk);
      setState(() {
        _store = s;
        _run++;
      });
      await _wait(1500);
      if (!mounted) return;
      final mid = MediaQuery.sizeOf(context).center(Offset.zero);
      Future<void> flicks(double way) async {
        for (var i = 0; i < 3; i++) {
          await _drag(mid + Offset(0, 150 * way), mid - Offset(0, 150 * way), 110);
          await _wait(1100);
        }
      }

      await _time('$n still', () => _wait(1500), rest: 0);
      await _time('$n step', () async {
        for (var i = 0; i < 4; i++) {
          await _tap('Earlier memory');
          await _wait(600);
        }
      }, rest: 300);
      await _time('$n slow drag', () => _drag(mid + const Offset(0, 150), mid - const Offset(0, 150), 2000), rest: 500);
      await _time('$n flick', () => flicks(1), rest: 500);
      await _time('$n pinch out', () => _drag(mid - const Offset(140, 140), mid - const Offset(8, 8), 700, from2: mid + const Offset(140, 140), to2: mid + const Offset(8, 8)), rest: 300);
      await _time('$n far flick', () => flicks(-1), rest: 500);
      for (var i = 0; i < 2; i++) {
        await _drag(mid - const Offset(140, 140), mid - const Offset(8, 8), 300, from2: mid + const Offset(140, 140), to2: mid + const Offset(8, 8));
      }
      await _time('$n furthest drag', () => _drag(mid - const Offset(0, 120), mid + const Offset(0, 150), 1500), rest: 300);
      LinesController? c;
      void look(Element e) {
        if (e.widget case final LinesView v) c = v.controller;
        e.visitChildren(look);
      }

      WidgetsBinding.instance.rootElement!.visitChildren(look);
      _say('$n furthest zoom ${c?.zoom.toStringAsFixed(3)}, length ${c?.room.start.round()}');
      c?.setZoom(1);
      await _time('$n play', () async {
        await _tap('Play your life back');
        await _wait(5000);
        await _tap('Pause');
      }, rest: 300);
      await _close();
    }
    _flat = false;
  }

  EditableTextState? _editable() {
    EditableTextState? out;
    void look(Element e) {
      if (e is StatefulElement && e.state is EditableTextState) out = e.state as EditableTextState;
      e.visitChildren(look);
    }

    WidgetsBinding.instance.rootElement!.visitChildren(look);
    return out;
  }

  /// Nothing should be drawn while nothing moves, once the air has settled.
  Future<void> _still() async {
    for (final many in [0, 2500]) {
      await _open(await _diary(many, many == 0 ? Hour.dusk : Hour.night));
      for (var i = 0; i < 20; i++) {
        _frames.clear();
        await _wait(1000);
        final s = _scene!;
        _say('at rest $i: ${_frames.length} frames, ${SchedulerBinding.instance.transientCallbackCount} tickers, ${s.root.children.first.children.length} pieces');
      }
      await _close();
    }
  }

  /// Walking to a memory and standing there, on a clear day and in the rain.
  Future<void> _air() async {
    for (final sky in ['clear', 'storm', 'snow']) {
      await _open(await _diary(2500, Hour.dusk, sky));
      await _tap('Earlier memory');
      await _wait(1500);
      await _time('$sky walk', () async {
        for (var i = 0; i < 5; i++) {
          await _tap('Earlier memory');
          await _wait(600);
        }
      });
      // Held down: never at rest, where it is drawn less often on purpose.
      await _time('$sky on and on', () => _tap('Earlier memory', 3000), rest: 0);
      await _time('$sky stand', () => _wait(3500), rest: 0);
      await _close();
    }
  }

  /// The same walk with the picture drawn more and less finely, and with one
  /// or two pictures under way at once.
  Future<void> _tuning() async {
    await _open(await _diary(2500, Hour.dusk));
    for (final (aa, scale, flight) in const [
      (AntiAliasingMode.auto, .8, 1),
      (AntiAliasingMode.auto, .75, 1),
      (AntiAliasingMode.auto, .7, 1),
      (AntiAliasingMode.auto, .65, 1),
      (AntiAliasingMode.fxaa, .8, 1),
    ]) {
      _scene!
        ..antiAliasingMode = aa
        ..renderScale = scale
        ..maxGpuFramesInFlight = flight;
      await _time('tune ${aa.name} $scale x$flight', () => _tap('Earlier memory', 3000), rest: 1000);
    }
    await _tap('See it all');
    await _wait(1800);
    for (final scale in [.8, .7, .6]) {
      _scene!
        ..antiAliasingMode = AntiAliasingMode.auto
        ..renderScale = scale;
      await _time('tune above $scale', () => _tap('Later memory', 3000), rest: 1000);
    }
    await _close();
  }

  /// The introduction, page by page.
  Future<void> _intro() async {
    setState(() {
      _store = null;
      _doing = 'intro';
    });
    await _wait(200);
    await _time('intro open', () => _wait(1500));
    for (final page in ['walk', 'people', 'fields', 'last']) {
      await _time('intro $page', () => _tap('Next'), rest: 2600);
    }
    await _wait(6000);
    await _time('intro still', () => _wait(1500));
    setState(() => _doing = 'Getting ready…');
    await _wait(500);
  }

  /// The same spot at each fineness, long enough for a screenshot.
  Future<void> _look() async {
    await _open(await _diary(0, Hour.dusk));
    for (final (aa, scale) in const [(AntiAliasingMode.auto, 1.0), (AntiAliasingMode.auto, .7), (AntiAliasingMode.auto, .5), (AntiAliasingMode.fxaa, .8)]) {
      _scene!
        ..antiAliasingMode = aa
        ..renderScale = scale;
      _repaint();
      await _wait(1000);
      _say('LOOK ${aa.name} $scale');
      await _wait(6000);
    }
    await _close();
  }

  /// One more frame, moving nothing.
  void _repaint() {
    void look(Element e) {
      if (e is StatefulElement && e.widget is ValleyPage) e.markNeedsBuild();
      e.visitChildren(look);
    }

    WidgetsBinding.instance.rootElement!.visitChildren(look);
  }

  /// Memory, after a lot of walking and after coming and going.
  Future<void> _leaks() async {
    final mid = MediaQuery.sizeOf(context).center(Offset.zero), s = await _diary(2500, Hour.dusk);
    int mb() => ProcessInfo.currentRss >> 20;
    await _open(s);
    final out = ['${mb()}'];
    for (var lap = 0; lap < 6; lap++) {
      for (var i = 0; i < 5; i++) {
        await _drag(mid - const Offset(0, 150), mid + const Offset(0, 200), 90);
        await _wait(500);
      }
      await _tap('Today');
      await _wait(2500);
      out.add('${mb()}');
    }
    _say('memory walking, MB: ${out.join(' ')}');
    await _close();
    out.clear();
    for (var i = 0; i < 8; i++) {
      await _open(s);
      await _close();
      out.add('${mb()}');
    }
    _say('memory coming and going, MB: ${out.join(' ')}');
  }
}
