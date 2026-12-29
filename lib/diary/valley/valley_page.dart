import 'dart:async';
import 'dart:math' as math;

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/services.dart';
import 'package:flutter_scene/scene.dart' hide Material;
import 'package:material_ui/material_ui.dart';
import 'package:vector_math/vector_math.dart' as vm;

import '../../telemetry/telemetry.dart';
import '../ai/ai_setup.dart';
import '../ai/talk_ai.dart';
import '../ai/talk_page.dart';
import '../browse_page.dart';
import '../entry_page.dart';
import '../lines/people_page.dart';
import '../model.dart';
import '../person_page.dart';
import '../settings_page.dart';
import '../sheets.dart';
import '../sky/wish.dart';
import '../store.dart';
import '../theme.dart';
import '../when_sheet.dart';
import '../widgets.dart';
import '../write_page.dart';
import 'air.dart';
import 'chunk.dart' show Look;
import 'eye.dart';
import 'land.dart';
import 'motion.dart';
import 'on.dart';
import 'pieces.dart';
import 'world.dart';

/// The light the valley should be in: yours if you picked one, or the day's.
Hour valleyHour(DiaryStore store, DateTime now) => Hour.values.asNameMap()[store.settings[valleyLightKey]] ?? Hour.at(now);

/// The diary as a place. You stand at today, at the edge of what isn't made
/// yet; every memory is a lantern further back along your path, and everyone
/// in your life walks beside it.
/// Everything the tabs do is done from here.
class ValleyPage extends StatefulWidget {
  const ValleyPage({super.key});

  @override
  State<ValleyPage> createState() => _ValleyPageState();
}

class _ValleyPageState extends State<ValleyPage> with TickerProviderStateMixin, WidgetsBindingObserver {
  final _view = SceneViewController(), _opened = Stopwatch()..start();
  ValleyWorld? _world;
  late final Motion _m = Motion(this, _moved, onStep: HapticFeedback.selectionClick);
  late final Eye _eye = Eye(_world!, _m);

  late final _up = _dial(1500), _near = _dial(1100), _desk = _dial(750), _low = _dial(900), _tall = _dial(700), _fresh = _dial(1900)..value = 1;
  late final _play = _dial(12000)..addStatusListener((s) => s == AnimationStatus.completed ? _stop() : null);
  AnimationController _dial(int ms) => AnimationController(vsync: this, duration: Duration(milliseconds: ms))..addListener(_moved);

  /// The breeze and the weather. When you stand still they draw the land by
  /// themselves, thirty times a second: a timer and not a ticker, which would
  /// have the whole screen drawn as often as the phone can.
  final _air = Air(), _beat = Stopwatch()..start();
  Timer? _breath;
  void _breathe() {
    if (_breath?.isActive ?? false) return;
    _breath = Timer.periodic(const Duration(milliseconds: 33), (t) {
      if (_dirty || _beat.elapsedMilliseconds < 28) return;
      _draw(moving: false);
      if (_air.resting(_weather)) t.cancel();
    });
  }

  /// The weather where you are: between two days, some of each. Rushing past,
  /// or looking from above, there is none.
  Sky get _weather {
    if (_writing || _finding || _play.isAnimating) return Sky.clear;
    if (_reading && _at != null) return Sky.of(_at!.weather);
    final all = _world!.stops, i = _m.u.floor().clamp(0, all.length - 1), j = math.min(i + 1, all.length - 1);
    final a = Sky.of(all[i].memory?.weather), b = Sky.of(all[j].memory?.weather);
    if (identical(a, b) && _m.calm == 1) return a;
    return Sky.lerp(Sky.clear, Sky.lerp(a, b, ease(_m.u - i)), _m.calm);
  }

  DiaryNav? _nav;
  Timer? _clock, _wish;
  int _revision = -1;
  DateTime _day = DateTime(0);

  /// The entry being read, or just closed.
  Memory? _at;
  bool _reading = false, _writing = false, _finding = false, _shown = false, _still = false, _meteor = false;

  /// An entry just planted: its light comes on as you watch.
  String? _freshId;
  vm.Vector3? _sownAt, _grownAt;

  /// What the words over the valley need from the diary, looked up when it
  /// changes and not on every frame.
  Map<String, Entry> _entries = const {};
  Entry? _onThisDay;
  List<Entry> _theirs = const [];

  /// Something moved since the last frame was drawn. However many things
  /// moved, the valley is worked out once.
  bool _dirty = true;
  late PerspectiveCamera _cam;

  /// The panel's own instance, so walking behind it never searches again.
  late final Widget _browse = BrowsePage(panel: true, onLook: _looked, onOpen: (e) => _openId(e.id));

  /// Big days, and what to call them from a distance.
  List<(Memory, String)> _big = const [];

  DiaryStore get _store => DiaryScope.read(context);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _veil = AnimationController(vsync: this, duration: _fade, animationBehavior: AnimationBehavior.preserve);
    TalkAi.instance.addListener(_talk);
    _clock = Timer.periodic(const Duration(minutes: 1), (_) => _keepUp());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = MediaQuery.disableAnimationsOf(context);
    for (final (c, ms) in [(_up, 1500), (_low, 900), (_near, 1100), (_desk, 750), (_tall, 700), (_fresh, 1900)]) {
      c.duration = Duration(milliseconds: _still ? 1 : ms);
    }
    DiaryScope.of(context);
    final current = ModalRoute.isCurrentOf(context) ?? true;
    if (_world == null || current) _keepUp();
    if (_nav == null) {
      _nav = DiaryScope.nav(context)..addListener(_onNav);
      _maybeWish();
    }
  }

  /// Takes in whatever changed while you were elsewhere: the diary, the day,
  /// the light. Not while a page is over it, so typing never moves the land.
  void _keepUp() {
    if (!mounted || _writing) return;
    final store = _store, now = DateTime.now(), w = _world;
    if (w == null || store.revision != _revision || !DateUtils.isSameDay(_day, now)) {
      if (w != null && !(ModalRoute.of(context)?.isCurrent ?? true)) return;
      _refresh();
    } else if (valleyHour(store, now) != w.look.hour) {
      w.show(w.map, Look(valleyHour(store, now), w.look.only));
      _soon();
    }
  }

  void _refresh() {
    final store = _store, now = DateTime.now(), w = _world;
    _revision = store.revision;
    _day = now;
    final map = ValleyMap.of(store, before: w?.map, now: now);
    if (w == null) {
      _world = ValleyWorld(map, Look(valleyHour(store, now)), onReady: _landed);
      _talk();
      _m
        ..count = _world!.stops.length
        ..jump(0);
    } else {
      final t = w.timeAt(_m.u), on = _m.u.round(), id = w.stops[on.clamp(0, w.stops.length - 1)].memory?.id, only = w.look.only;
      w.show(map, Look(valleyHour(store, now), only != null && store.person(only) == null ? null : only));
      var i = on == 0 ? 0 : (id == null ? -1 : w.indexOf(id));
      if (i < 0) i = w.stopAt(t);
      _m.settle(w.stops.length, i + (_m.u - on));
      if (_at case final a?) _at = [for (final m in map.memories) if (m.id == a.id) m].firstOrNull ?? a;
    }
    _entries = {for (final e in store.entries) e.id: e};
    _onThisDay = store.onThisDay(now).firstOrNull;
    _readTheirs();
    _big = [
      for (final m in map.memories)
        if (m.big != null) (m, switch (_entries[m.id]!.short) { '' => m.big!.label, final s => s }),
    ];
    _soon();
  }

  void _readTheirs() {
    final only = _world!.look.only;
    _theirs = only == null ? const [] : _store.entriesWith(only);
  }

  /// The graphics chip has everything it needs to draw land.
  bool _warm = false;
  void _warming(WarmUpProgress p) {
    if (!p.done || _warm) return;
    _warm = true;
    // Reported in the middle of its own work: the first frame comes after.
    WidgetsBinding.instance.addPostFrameCallback((_) => _landed());
    WidgetsBinding.instance.scheduleFrame();
  }

  /// Another piece of land is ready.
  void _landed() {
    final w = _world;
    if (!mounted || w == null) return;
    if (!_writing && w.ready(w.plotZ ?? w.map.todayZ)) w.unsow();
    if (!_shown && _warm && w.ready(w.map.todayZ)) {
      _shown = true;
      ValleyGate.drawn();
      Telemetry.timing('valley.open', _opened.elapsedMilliseconds);
    }
    _soon();
  }

  void _talk() {
    _world?.sitting(TalkAi.instance.possible);
    _soon();
  }

  /// Draws again after this frame's building is done.
  bool _asked = false;
  void _soon() {
    if (_asked) return;
    _asked = true;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        _asked = false;
        _moved();
      })
      ..scheduleFrame();
  }

  Memory? get _here => _world!.stops[_m.u.round().clamp(0, _world!.stops.length - 1)].memory;

  /// How clearly the nearest memory's words show.
  double get _words => _play.isAnimating ? 0 : (_m.calm * 1.3 - .3).clamp(0.0, 1.0) * (1 - (_m.u - _m.u.round()).abs() * 2.2).clamp(0.0, 1.0);

  void _moved() {
    final w = _world;
    if (w == null || !mounted) return;
    if (_play.isAnimating) _m.jump((w.stops.length - 1) * (1 - _play.value));
    if (!_still && !_writing) {
      _air.wake();
      _breathe();
    }
    _dirty = true;
    setState(() {});
  }

  /// Works out where you look from and every light, for the frame being built.
  void _draw({bool moving = true}) {
    _dirty = false;
    final w = _world!, dt = math.min(.1, _beat.elapsedMicroseconds / 1e6);
    _beat.reset();
    _still ? _air.still(_weather) : _air.advance(dt, _weather);
    final fresh = Curves.easeOutCubic.transform(_fresh.value), coming = _freshId != null && (_fresh.value < 1 || _fresh.isAnimating);
    _eye
      ..up = _up.value
      ..low = ease(_low.value)
      ..near = _near.value
      ..desk = _desk.value
      ..tall = _tall.value
      ..at = _at
      ..plot = _sownAt == null ? null : _sownAt! + ((_grownAt ?? _sownAt!) - _sownAt!) * ease(_fresh.value);
    _cam = _eye.camera;
    w.feel(_air, w.zAt(_m.u), ease(_up.value));
    w.draw(
      w.zAt(_m.u),
      _cam.position,
      up: ease(_up.value),
      moving: moving,
      freshId: coming ? _freshId : null,
      fresh: fresh,
      focus: coming ? w.stops.elementAtOrNull(w.indexOf(_freshId!))?.memory : _at ?? _here,
      focused: coming ? ease(_fresh.value) : _at != null ? .35 : _finding ? 0 : _words,
    );
    _view.requestFrame();
  }

  // Getting about -------------------------------------------------------------

  void _go(double to, {bool slow = false, VoidCallback? then}) {
    if (_still) {
      _m.jump(to);
      _moved();
      then?.call();
    } else {
      _m.goTo(to, slow: slow, then: then);
    }
  }

  void _rise(bool up) => _up.animateTo(up ? 1 : 0, curve: Curves.easeInOutSine);

  /// Asked for from another page: today, a moment, or finding something.
  void _onNav() {
    final nav = _nav!, w = _world;
    if (!mounted || w == null) return;
    if (nav.tab == 2) {
      _find(true);
    } else {
      if (_finding) _find(false);
      if (nav.tab == 1 && nav.linesAt != null) {
        if (w.look.only != null) _pick(null);
        _rise(false);
        final i = w.indexOf(nav.linesOf ?? '');
        _go((i < 0 ? w.stopAt(nav.linesAt!) : i).toDouble());
      } else {
        _rise(nav.tab == 1);
        if (nav.tab == 0) _go(0);
      }
      nav.linesAt = null;
      nav.tab = 0;
    }
  }

  void _stop() {
    if (_tour != null) {
      _tour!.cancel();
      _tour = null;
      _veil.reverse();
      return _moved();
    }
    if (!_play.isAnimating && _play.value == 0) return;
    _play
      ..stop()
      ..value = 0;
    _go(_m.u.roundToDouble());
  }

  /// Your life from the start, walked for you.
  void _playBack() {
    _rise(false);
    if (_still) {
      final all = _world!.stops;
      return _show(lifeInSteps(all.length, [for (final (i, s) in all.indexed) if (s.memory?.big != null) i]));
    }
    _play.duration = Duration(milliseconds: (4000 + 260 * _world!.stops.length).clamp(8000, 45000));
    _play.forward(from: 0);
  }

  /// With animations off your life isn't flown through. It's shown a memory at
  /// a time instead, each fading into the next.
  Timer? _tour;

  /// The fade between two of them. It keeps its own pace: with animations off
  /// Flutter hurries the others along, and this would only be a dark flash.
  late final AnimationController _veil;
  bool get _playing => _play.isAnimating || _tour != null;

  void _show(List<int> steps) {
    _veil.forward();
    _tour = Timer(_fade, () {
      _go(steps.first.toDouble());
      _unveil(steps.sublist(1), 40);
    });
    _moved();
  }

  static const _fade = Duration(milliseconds: 600);

  /// Once the land there is ready, which far away takes a moment.
  void _unveil(List<int> next, int tries) {
    final w = _world!;
    if (!w.ready(w.zAt(_m.u)) && tries > 0) {
      _tour = Timer(const Duration(milliseconds: 50), () => _unveil(next, tries - 1));
      return;
    }
    _veil.reverse();
    if (next.isEmpty) {
      // Today.
      _tour = null;
    } else {
      // Long enough to read.
      final words = _entries[_here?.id]?.text.length ?? 0;
      _tour = Timer(Duration(milliseconds: (2400 + words * 45).clamp(3000, 6000)), () => _show(next));
    }
    _moved();
  }

  void _pick(String? id) {
    final w = _world!, t = w.timeAt(_m.u), today = _m.u < .5;
    w.show(w.map, Look(w.look.hour, id));
    _readTheirs();
    _m
      ..count = w.stops.length
      ..jump(today ? 0 : w.stopAt(t).toDouble());
    _soon();
  }

  Future<void> _open(Memory m) async {
    final w = _world!, i = w.indexOf(m.id);
    if (_reading || i < 0) return;
    HapticFeedback.lightImpact();
    FocusManager.instance.primaryFocus?.unfocus();
    if (!_finding && _up.value > 0) _rise(false);
    // Far away, you walk there first.
    if ((i - _m.u).abs() > 12) {
      _reading = true;
      _go(i.toDouble(), then: () {
        _reading = false;
        if (mounted) _open(m);
      });
      return;
    }
    _reading = true;
    _at = m;
    _go(i.toDouble(), slow: true);
    unawaited(_near.forward(from: 0));
    await Navigator.push(context, EntryPage.route(m.id, over: true));
    _reading = false;
    if (!mounted) return;
    await _near.reverse();
    if (!mounted || _reading) return;
    _at = null;
    _moved();
  }

  void _openId(String id) {
    final m = _world!.map.memories.where((m) => m.id == id).firstOrNull;
    if (m == null) return;
    if (_world!.indexOf(id) < 0) _pick(null);
    _open(m);
  }

  void _find(bool on) {
    if (on == _finding) return;
    final w = _world!, t = w.timeAt(_m.u), today = _m.u < .5;
    if (!on) {
      FocusManager.instance.primaryFocus?.unfocus();
      _nav!.tab = 0;
      w.find(null);
      _m
        ..count = w.stops.length
        ..jump(today ? 0 : w.stopAt(t).toDouble());
    } else if (w.look.only != null) {
      _pick(null);
    }
    setState(() => _finding = on);
    _rise(on);
    on ? _low.forward() : _low.reverse();
  }

  /// What's found lights up, and you go to the nearest of it.
  void _looked(Set<String>? ids) {
    final w = _world!, t = w.timeAt(_m.u);
    w.find(ids);
    _m.count = w.stops.length;
    _m.jump(ids == null || ids.isEmpty ? w.stopAt(t).toDouble() : w.stopAt(t).clamp(1, w.stops.length - 2).toDouble());
    _moved();
  }

  // Writing -------------------------------------------------------------------

  Future<void> _write({String? person, FuzzyDate? date}) async {
    if (_writing) return;
    final w = _world!, plot = Plot(), store = _store;
    _writing = true;
    w
      ..plotZ = date == null ? null : w.zAt(_m.u)
      ..plotSide = hashOf(plot.id) < .5 ? -1 : 1
      // Out of the way of the plot.
      ..sitting(false);
    _sownAt = w.plot;
    _grownAt = null;
    _tall.value = 0;
    w.sow(null, null);
    plot.addListener(() {
      w.sow(plot.color, plot.big);
      plot.big == null ? _tall.reverse() : _tall.forward();
      _moved();
    });
    if (date == null) _go(0);
    if (_up.value > 0) _rise(false);
    unawaited(_desk.forward());
    await Navigator.push(context, WritePage.route(withPerson: person, date: date, plot: plot));
    _writing = false;
    if (!mounted) return;
    _talk();
    final id = plot.entryId;
    if (id == null || store.entry(id) == null) {
      w.unsow();
      _keepUp();
      await _desk.reverse();
      _sownAt = null;
      return;
    }
    // Planted: the plot stays until the land has the new field in it.
    HapticFeedback.mediumImpact();
    if (w.look.only != null) _pick(null);
    _refresh();
    final i = w.indexOf(id), m = i < 0 ? null : w.stops[i].memory;
    if (m == null) {
      _desk.reverse();
      return;
    }
    _freshId = id;
    _fresh.value = 0;
    void light() => _fresh.forward(from: 0).whenComplete(() {
      _freshId = null;
      if (mounted) _moved();
    });
    if (date == null && i == 1) {
      _m.jump(1);
      _grownAt = vm.Vector3(m.fieldX, w.map.ground(m.fieldX, m.z), m.z);
      light();
      await Future<void>.delayed(Duration(milliseconds: _still ? 0 : 900));
      if (!mounted || _writing) return;
      await _desk.reverse();
    } else {
      // It belongs somewhere else in your life: you're walked there.
      _go(i.toDouble(), slow: true, then: light);
      await _desk.reverse();
    }
    if (!_writing) _sownAt = null;
    _maybeWish();
  }

  void _maybeWish() {
    _wish?.cancel();
    if (_still || !wishEarned(_store, DateTime.now())) return;
    _wish = Timer(Duration(seconds: 6 + math.Random().nextInt(14)), () {
      if (!mounted || _finding || _up.value > .1 || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
      if (_world!.light.stars <= 0 || !wishEarned(_store, DateTime.now())) return;
      wishSeen(_store, DateTime.now());
      setState(() => _meteor = true);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _keepUp();
      _maybeWish();
      _moved();
    } else {
      _stop();
      _breath?.cancel();
      ValleyGate.steady();
    }
  }

  // Touch ---------------------------------------------------------------------

  void _tap(Offset p, Size size) {
    if (_playing) return _stop();
    final lens = Lens(_cam, size), w = _world!;
    double off(vm.Vector3 at) {
      final s = lens.of(at);
      return s == null ? 1e9 : (s - p).distance;
    }

    if (w.fire case final f? when _m.u < .5 && _up.value < .3 && off(f + vm.Vector3(0, .5, 0)) < 44) return TalkPage.open(context);
    Memory? best;
    var d = 36.0;
    final z = w.zAt(_m.u);
    final (a, b) = w.map.between(z + 30 + 50 * _up.value, z - 260);
    for (final m in w.map.memories.sublist(a, b)) {
      if (w.indexOf(m.id) < 0) continue;
      for (final spot in [
        w.lanternOf(m),
        if (m.big != null) w.landmarkOf(m) + vm.Vector3(0, ValleyMap.tall(m.big!) * .6, 0),
        if (_up.value > .5) vm.Vector3(m.fieldX, w.map.ground(m.fieldX, m.z), m.z),
      ]) {
        final o = off(spot);
        if (o < d) (d, best) = (o, m);
      }
    }
    if (best != null) _open(best);
  }

  // One finger walks you through your life, two rise and fall.
  double _pinchUp = 0;
  bool _pinching = false;
  void _scaleStart(ScaleStartDetails d) {
    _stop();
    _pinching = d.pointerCount > 1 && !_finding;
    _pinchUp = _up.value;
    if (!_pinching) _m.grab();
  }

  void _scaleUpdate(ScaleUpdateDetails d) {
    if (d.pointerCount > 1 && !_finding) {
      _pinching = true;
      _up.value = (_pinchUp - math.log(d.scale) * .9).clamp(0.0, 1.0);
    } else if (!_pinching) {
      _m.drag(d.focalPointDelta.dy, d.sourceTimeStamp);
    }
  }

  void _scaleEnd(ScaleEndDetails d) {
    if (!_pinching) return _m.release(d.velocity.pixelsPerSecond.dy);
    if (_up.value > 0 && _up.value < 1) {
      _up.animateTo(_up.value > (_pinchUp > .5 ? .8 : .2) ? 1 : 0, duration: Duration(milliseconds: _still ? 1 : 700), curve: Curves.easeOutCubic);
    }
    if (d.pointerCount == 0) _m.release(0);
  }

  // The screen ----------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    if (_dirty) _draw();
    final w = _world!, store = DiaryScope.read(context), pad = MediaQuery.viewPaddingOf(context), up = _up.value, near = _near.value;
    return PopScope(
      canPop: !_finding && up < .5 && w.look.only == null && !_playing,
      onPopInvokedWithResult: (did, _) {
        if (did) return;
        if (_playing) return _stop();
        if (_finding) return _find(false);
        if (w.look.only != null) return _pick(null);
        _rise(false);
      },
      child: Scaffold(
        backgroundColor: dark,
        resizeToAvoidBottomInset: false,
        body: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.35,
          child: LayoutBuilder(
            builder: (context, box) {
              final size = box.biggest, today = _m.u < .5, t = w.timeAt(_m.u), here = _here, playing = _playing;
              final chrome = (1 - near) * (1 - _desk.value) * (_finding ? 0.0 : 1.0), tools = playing ? 0.0 : chrome;
              final said = here == null ? 0.0 : _words * chrome;
              final ask = today && w.look.only == null ? (1 - up * 3).clamp(0.0, 1.0) * tools * (1 - _m.u * 2).clamp(0.0, 1.0) : 0.0;
              final low = math.max(ask, said), wide = size.width >= 600 ? (size.width - 560) / 2 : 0.0;
              return Stack(
                children: [
                  Positioned.fill(
                    child: Semantics(
                      label: 'Your valley. You’re at ${today ? 'today' : t.floor()}. Drag up and down to walk through your memories, pinch to see it all from above.',
                      // Its own layer: a ripple, a name or the search panel
                      // moving over the land never has it drawn again.
                      child: RepaintBoundary(
                        child: SceneView(
                          w.scene,
                          renderMode: SceneRenderMode.onDemand,
                          controller: _view,
                          // One, never more: a second one finds the chip still
                          // busy with the first, is held back and asks again,
                          // and the valley would never stop drawing.
                          settleFrames: 1,
                          cameraBuilder: (_) => _cam,
                          warmUp: true,
                          warmUpExtraNodes: w.samples,
                          onWarmUpProgress: _warming,
                        ),
                      ),
                    ),
                  ),
                  // Quiet ground under anything you read.
                  Positioned.fill(
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            stops: [0, .2 + .06 * up, .5, .72, 1],
                            colors: [
                              dark.withValues(alpha: .34 + .46 * up * chrome),
                              dark.withValues(alpha: 0),
                              dark.withValues(alpha: 0),
                              dark.withValues(alpha: low * .6),
                              dark.withValues(alpha: (.35 + low * .57) * math.max(chrome, .4)),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (_meteor) Positioned.fill(key: const ValueKey('meteor'), child: Meteor(onDone: () => setState(() => _meteor = false))),
                  Positioned.fill(
                    key: const ValueKey('touch'),
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      excludeFromSemantics: true,
                      onTapUp: (d) => _tap(d.localPosition, size),
                      onScaleStart: _scaleStart,
                      onScaleUpdate: _scaleUpdate,
                      onScaleEnd: _scaleEnd,
                    ),
                  ),
                  // In a layer of their own: they come and go as you walk, and
                  // what's after them in the list must keep its place (a held
                  // button, a search half typed).
                  Positioned.fill(
                    key: const ValueKey('names'),
                    child: Stack(
                      children: [
                        if (up < .5 && chrome > 0) ..._signs(size, chrome * (1 - up * 2)),
                        if (up > .75 && !_finding && near == 0) ..._above(store, size, ((up - .75) * 4).clamp(0.0, 1.0)),
                      ],
                    ),
                  ),
                  if (chrome > 0) ...[
                    Positioned(left: wide + 24, right: wide + 128, top: pad.top + 18, child: Opacity(opacity: chrome, child: _title(store, today && up < .5 && !playing, t))),
                    if (tools > 0) ...[
                      Positioned(right: wide + 16, top: pad.top + 18, child: Opacity(opacity: tools, child: _corner(up))),
                      if (w.stops.length > 2)
                        Positioned(
                          key: const ValueKey('steps'),
                          right: wide + 16,
                          bottom: pad.bottom + 236,
                          child: Opacity(
                            opacity: tools,
                            child: Steps(
                              onStep: (by) => _still ? _go((_m.u.round() + by).clamp(0, w.stops.length - 1).toDouble()) : _m.step(by),
                              onHold: _m.hold,
                              canBack: _m.u < w.stops.length - 1.5,
                              canOn: _m.u > .5,
                            ),
                          ),
                        ),
                    ],
                    if (ask > 0) Positioned(key: const ValueKey('ask'), left: wide + 24, right: wide + 24, bottom: pad.bottom + 98, child: Opacity(opacity: ask, child: _asking(store))),
                    if (said > 0) Positioned(key: const ValueKey('said'), left: wide + 24, right: wide + 24, bottom: pad.bottom + 98, child: Opacity(opacity: said, child: _saying(store, here!))),
                    if (up > .75 && low < .05 && tools > 0) Positioned(left: wide + 24, right: wide + 84, bottom: pad.bottom + 92, child: _missing(store)),
                    // Between two memories shown one at a time.
                    Positioned.fill(
                      key: const ValueKey('veil'),
                      child: IgnorePointer(child: FadeTransition(opacity: _veil, child: const ColoredBox(color: dark))),
                    ),
                    if (tools > 0)
                      Positioned(left: wide + 16, right: wide + 16, bottom: pad.bottom + 26, child: Opacity(opacity: tools, child: _bar(store, today, up, t)))
                    else if (playing)
                      Positioned(left: 0, right: 0, bottom: pad.bottom + 26, child: Center(child: ValleyPill('Stop here', _stop))),
                  ],
                  if (_finding) _finder(size, pad, near, wide),
                  // Until the first piece of land is there.
                  Positioned.fill(
                    key: const ValueKey('cover'),
                    child: IgnorePointer(
                      child: AnimatedOpacity(opacity: _shown ? 0 : 1, duration: const Duration(milliseconds: 700), child: const ColoredBox(color: dark)),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  /// Readable against the sky, whatever passes behind it.
  static TextStyle _clear(TextStyle s) => s.copyWith(shadows: const [Shadow(color: Color(0x8C1A1030), blurRadius: 14), Shadow(color: Color(0x591A1030), blurRadius: 4)]);

  Widget _title(DiaryStore store, bool today, double t) {
    final w = _world!, p = w.look.only == null ? null : store.person(w.look.only!), now = DateTime.now();
    if (p != null) {
      final n = _theirs;
      return Semantics(
        button: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => Navigator.push(context, PersonPage.route(p.id)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(p.called, maxLines: 2, overflow: TextOverflow.ellipsis, style: _clear(Txt.serif(36, color: p.color, height: 1.1))),
              const SizedBox(height: 4),
              Text(
                n.isEmpty
                    ? 'Nothing written yet'
                    : n.length == 1
                    ? 'One memory, ${n.first.date.year}'
                    : '${n.length} memories, ${n.last.date.year == n.first.date.year ? n.first.date.year : '${n.last.date.year} to ${n.first.date.year}'}',
                style: _clear(Txt.sans(15, color: cream)),
              ),
              const SizedBox(height: 2),
              Text('About ${p.called}', style: Txt.sans(15, color: flame, weight: FontWeight.w600)),
            ],
          ),
        ),
      );
    }
    final year = t.floor(), age = (t - w.map.born).floor();
    final sub = today
        ? '${now.day} ${monthName(now.month)}'
        : !w.map.hasBirthday
        ? ''
        : age <= 0
        ? 'The year you were born'
        : year >= now.year
        ? 'You’re $age'
        : 'You were $age';
    return IgnorePointer(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FittedBox(fit: BoxFit.scaleDown, child: Text(today ? weekdayName(now) : '$year', maxLines: 1, style: _clear(Txt.serif(38, color: cream, height: 1.1)))),
          if (sub.isNotEmpty) ...[const SizedBox(height: 4), Text(sub, style: _clear(Txt.sans(15, color: cream)))],
        ],
      ),
    );
  }

  /// On the ground, talking and settings. From above, your people and your
  /// life played back.
  Widget _corner(double up) => up < .5
      ? Row(
          children: [
            const TalkButton(),
            const SizedBox(width: 8),
            ValleyRound(icon: FluentIcons.settings_24_regular, label: 'Diary settings', onTap: () => Navigator.push(context, SettingsPage.route())),
          ],
        )
      : Row(
          children: [
            if (_world!.stops.length > 3) ...[
              ValleyRound(icon: FluentIcons.play_24_regular, label: 'Play your life back', onTap: _playBack),
              const SizedBox(width: 8),
            ],
            ValleyRound(icon: FluentIcons.people_24_regular, label: 'People', onTap: () => Navigator.push(context, PeoplePage.route())),
          ],
        );

  Widget _asking(DiaryStore store) {
    final first = _onThisDay;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(padding: EdgeInsets.only(right: 68, bottom: 14), child: AiBanner()),
        if (store.entries.isEmpty) ...[
          Text('Nothing grows here yet. Your first entry plants the first field.', style: Txt.sans(15, color: cream, height: 1.4)),
          const SizedBox(height: 10),
        ],
        Semantics(
          button: true,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _write,
            child: Text('What stayed with\nyou today?', style: Txt.serif(29, color: cream, height: 1.22)),
          ),
        ),
        if (first != null)
          Row(
            children: [
              Expanded(
                child: Semantics(
                  button: true,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _openId(first.id),
                    child: Padding(
                      padding: const EdgeInsets.only(top: 10, bottom: 2),
                      child: Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(text: 'On this day in ${first.date.year}  ', style: Txt.sans(14, color: flame, weight: FontWeight.w600)),
                            TextSpan(text: first.text.trim().isEmpty ? 'a day you kept' : first.text.trim().replaceAll('\n', ' ')),
                          ],
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Txt.serif(15, color: cream, height: 1.4),
                      ),
                    ),
                  ),
                ),
              ),
              HushButton(first, color: cream),
            ],
          ),
      ],
    );
  }

  Widget _saying(DiaryStore store, Memory m) {
    final e = _entries[m.id];
    if (e == null) return const SizedBox.shrink();
    final who = [for (final id in m.people) ?store.person(id)?.called];
    final names = who.isEmpty ? '' : ', with ${who.length == 1 ? who.first : '${who.sublist(0, who.length - 1).join(', ')} and ${who.last}'}';
    return Semantics(
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _open(m),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${entryWhen(context, e, sep: ', ')}$names', maxLines: 2, overflow: TextOverflow.ellipsis, style: Txt.sans(14, color: cream)),
                  const SizedBox(height: 6),
                  Text(
                    e.text.trim().isEmpty ? (e.photos.isEmpty ? 'No words, just the day.' : 'A photo') : e.text.trim(),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: Txt.serif(20, color: cream, height: 1.4),
                  ),
                ],
              ),
            ),
            if (e.photos.isNotEmpty) ...[
              const SizedBox(width: 14),
              ClipRRect(borderRadius: BorderRadius.circular(12), child: DiaryPhoto(e.photos.first, width: 64, height: 64, cacheWidth: 200)),
            ],
          ],
        ),
      ),
    );
  }

  /// What the valley can't show yet, seen from above.
  Widget _missing(DiaryStore store) {
    final alone = store.people.length == 1, unborn = store.you.since == null;
    if (!alone && !unborn) return const SizedBox.shrink();
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        if (alone) ValleyPill('Add your people', () => Navigator.push(context, PeoplePage.route()), strong: true),
        if (unborn) ValleyPill('Set your birthday', () => askBirthday(context), strong: !alone),
      ],
    );
  }

  Widget _bar(DiaryStore store, bool today, double up, double t) {
    final w = _world!, only = w.look.only, p = only == null ? null : store.person(only);
    if (p != null) {
      return Row(
        children: [
          Flexible(child: ValleyPill('Write about ${p.called}', () => _write(person: p.id), strong: true)),
          const SizedBox(width: 8),
          ValleyPill('Show everyone', () => _pick(null)),
        ],
      );
    }
    final year = t.floor(), now = DateTime.now().year;
    Widget group(List<Widget> all) => FittedBox(fit: BoxFit.scaleDown, child: Row(spacing: 8, children: all));
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Flexible(
          child: group([
            ValleyPill(up > .5 ? 'Come down' : 'See it all', () => _rise(up <= .5)),
            if (store.entries.isNotEmpty) ValleyPill('Find', () => _find(true)),
          ]),
        ),
        const SizedBox(width: 8),
        if (today)
          ValleyPill('Write', _write, strong: true, icon: FluentIcons.edit_20_regular)
        else
          group([
            ValleyRound(
              icon: FluentIcons.add_24_regular,
              label: 'Add a memory from $year',
              onTap: () => _write(date: year >= now ? FuzzyDate.month(year, ((t - year) * 12).floor() + 1) : FuzzyDate.year(year)),
            ),
            ValleyPill('Today', () => _go(0)),
          ]),
      ],
    );
  }

  /// Search, filters and the calendar under the valley; what's found is lit.
  Widget _finder(Size size, EdgeInsets pad, double near, double wide) {
    final keys = MediaQuery.viewInsetsOf(context).bottom;
    final h = math.max(size.height * .58, math.min(size.height - pad.top - 90, keys + 260)), away = Curves.easeInOut.transform(near);
    return Positioned.fill(
      key: const ValueKey('find'),
      child: Stack(
        children: [
          Positioned(left: 16, top: pad.top + 18, child: Opacity(opacity: 1 - away, child: ValleyRound(icon: FluentIcons.dismiss_24_regular, label: 'Close', onTap: () => _find(false)))),
          Positioned(
            left: wide,
            right: wide,
            bottom: -h * away - h * (1 - Curves.easeOutCubic.transform((_up.value * 1.6).clamp(0, 1))),
            height: h,
            child: Material(
              color: Tone.page,
              clipBehavior: Clip.antiAlias,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
              child: Padding(
                padding: EdgeInsets.only(bottom: keys),
                child: _browse,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// The name of the big day you're coming to, over it. One at a time, and
  /// gone by the time you're there: its own words are below by then.
  List<Widget> _signs(Size size, double k) {
    final lens = Lens(_cam, size), w = _world!, out = <Widget>[], z = w.zAt(_m.u);
    var named = false;
    // Nearest first.
    for (final (m, name) in _big.reversed) {
      if (m.z > z + 10 || (w.look.only != null && !m.people.contains(w.look.only))) continue;
      final at = w.landmarkOf(m) + vm.Vector3(0, ValleyMap.tall(m.big!) + .6, 0), far = (at - _cam.position).length;
      if (far > 110) break;
      final s = lens.of(at);
      if (s == null) continue;
      // Ahead of you, near enough, and well on the screen. The others wait
      // unseen, so that each can fade in and out where it stands.
      final on = !named && z - m.z > 5 && far < 85 && s.dx > 50 && s.dx < size.width - 50 && s.dy > 160;
      named |= on;
      out.add(
        Positioned.fromRect(
          key: ValueKey(m.id),
          rect: Rect.fromCenter(center: Offset(s.dx.clamp(104, size.width - 104), s.dy - 14), width: 200, height: 26),
          child: IgnorePointer(
            child: AnimatedOpacity(
              opacity: on ? k : 0,
              duration: Duration(milliseconds: _still ? 0 : 250),
              child: Text(
                name,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Txt.sans(13, color: cream, weight: FontWeight.w600).copyWith(shadows: const [Shadow(color: Color(0xCC1A1030), blurRadius: 8)]),
              ),
            ),
          ),
        ),
      );
    }
    return out;
  }

  static final _tagAt = [for (var d = 4.0; d < 80; d += 3) d, for (var d = 1.0; d > -90; d -= 3) d];

  /// From above: the years down the side, and everyone's name on their path.
  List<Widget> _above(DiaryStore store, Size size, double k) {
    final lens = Lens(_cam, size), w = _world!, map = w.map, out = <Widget>[], pad = MediaQuery.viewPaddingOf(context), floor = size.height - (_m.u > .5 ? 235 : 120) - pad.bottom;
    final used = [Rect.fromLTRB(size.width - 76, size.height - 356 - pad.bottom, size.width, size.height)];
    final z0 = w.zAt(_m.u);
    var lastY = 1e9;
    // Clear of the title, which has a line more with someone picked.
    final top = pad.top + (w.look.only == null ? 92 : 122);
    for (var y = map.nowT.floor(); y > map.born; y--) {
      final z = map.zOf(y.toDouble());
      if (z < z0 - 300) continue;
      if (z > z0 + 80) break;
      final s = lens.at(-20, 0, z);
      if (s == null || s.dy < top || s.dy > floor || (lastY - s.dy).abs() < 34) continue;
      lastY = s.dy;
      out.add(Positioned(left: 8, top: s.dy - 9, child: IgnorePointer(child: Opacity(opacity: k * .85, child: Text('$y', style: Txt.sans(12, color: cream, weight: FontWeight.w600))))));
    }
    for (final t in map.trails) {
      final p = store.person(t.id);
      if (p == null || t.isYou) continue;
      // Below where you are if there's room, or else above.
      for (final dz in _tagAt) {
        final z = z0 + dz;
        if (z > t.z1 || z < t.z0 + 1 || z < map.todayZ + 1) continue;
        final x = t.at(z), s = lens.at(x, map.ground(x, z) + .3, z);
        if (s == null || s.dy > floor || s.dy < 150) continue;
        final width = math.min(150.0, 28.0 + p.called.length * 9), r = Rect.fromCenter(center: Offset(s.dx.clamp(44 + width / 2, size.width - width / 2 - 8), s.dy), width: width, height: 34);
        if (used.any((u) => u.overlaps(r))) continue;
        used.add(r);
        final lit = w.look.only == null || w.look.only == p.id;
        out.add(
          Positioned.fromRect(
            rect: r,
            child: Opacity(
              opacity: k * (lit ? 1 : .45),
              child: Semantics(
                button: true,
                label: 'Only memories with ${p.called}',
                excludeSemantics: true,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _pick(w.look.only == p.id ? null : p.id),
                  child: DecoratedBox(
                    decoration: BoxDecoration(color: const Color(0xD91A1030), borderRadius: BorderRadius.circular(17)),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      child: Center(child: Text(p.called, maxLines: 1, overflow: TextOverflow.ellipsis, style: Txt.sans(14, color: p.color, weight: FontWeight.w600))),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        break;
      }
    }
    return out;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    TalkAi.instance.removeListener(_talk);
    _nav?.removeListener(_onNav);
    _clock?.cancel();
    _wish?.cancel();
    _breath?.cancel();
    _tour?.cancel();
    ValleyGate.steady();
    _m.dispose();
    for (final c in [_up, _low, _near, _desk, _tall, _fresh, _play, _veil]) {
      c.dispose();
    }
    _world?.dispose();
    super.dispose();
  }
}
