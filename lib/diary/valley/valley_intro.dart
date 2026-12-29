import 'dart:async';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/services.dart';
import 'package:flutter_scene/scene.dart' hide Material;
import 'package:material_ui/material_ui.dart';

import '../first_run/sample_family.dart';
import '../model.dart';
import '../store.dart';
import '../theme.dart';
import 'air.dart';
import 'chunk.dart' show Look;
import 'eye.dart';
import 'land.dart';
import 'motion.dart';
import 'on.dart';
import 'pieces.dart';
import 'world.dart';

/// The welcome's made-up family, with enough written to walk through.
DiaryStore sampleValley({DateTime? now}) {
  final s = sampleFamily(now: now), today = now ?? DateTime.now(), y = today.year;
  final who = {for (final p in s.people) p.name: p.id};
  var n = 0;
  void write(FuzzyDate d, String text, List<String> people, double x, double yy, [Big? big, String? sky]) => s.putEntry(
    Entry(id: 'valley${n++}', date: d, written: today, text: text, people: [for (final p in people) who[p]!], feeling: Feeling(x, yy), weather: sky == null ? null : EntryWeather(tempC: 14, condition: sky))..big = big,
  );
  FuzzyDate ago(int days) => FuzzyDate.of(DateTime(y, today.month, today.day - days));
  write(ago(2), 'Sami learned the word “moon”. Everything is the moon now.', ['Sami', 'Imran'], .8, .5);
  write(ago(9), 'Rain all day. Read on the floor with the window open.', [], .6, -.6, null, 'rain');
  write(ago(23), 'Mum’s kitchen, Dad’s terrible jokes. I laughed until I couldn’t breathe.', ['Mum', 'Dad'], .9, .7);
  write(ago(48), 'A hard week. Zara called and just stayed on the line.', ['Zara'], -.5, -.3);
  write(ago(80), 'First swim of the year. Cold, then perfect.', ['Imran'], .7, .8);
  write(ago(120), 'The new flat. We ate dinner on boxes.', ['Imran', 'Sami'], .7, .6, Big.house);
  write(ago(210), 'Fog so thick the street disappeared.', [], .2, -.7, null, 'fog');
  write(ago(300), 'Zara finished her degree.', ['Zara', 'Mum', 'Dad'], .9, .6);
  write(FuzzyDate.month(y - 2, 3), 'Sami walked to me across the whole room.', ['Sami'], .9, .8);
  write(FuzzyDate.month(y - 3, 9), 'Sami was born.', ['Sami', 'Imran'], .9, .9, Big.tree);
  write(FuzzyDate.month(y - 5, 6), 'We got married in the rain.', ['Imran', 'Mum', 'Dad', 'Zara'], .95, .8, Big.arch, 'rain');
  write(FuzzyDate.month(y - 7, 2), 'Goodbye, Nani.', ['Nani', 'Mum'], -.8, -.6, Big.pond);
  return s;
}

/// Full screen, before the valley is turned on: what it is, how you move in
/// it and what stays the same, shown in a made-up family's valley. Pops
/// true when they want it.
class ValleyIntro extends StatefulWidget {
  const ValleyIntro({super.key, this.again = false});

  /// Looking back at it, with the valley already on.
  final bool again;

  static Route<bool> route({bool again = false}) => diaryRoute((_) => ValleyIntro(again: again), name: '/diary/valley/intro');

  @override
  State<ValleyIntro> createState() => _ValleyIntroState();
}

typedef _Page = ({String title, String text});

class _ValleyIntroState extends State<ValleyIntro> with TickerProviderStateMixin {
  static const List<_Page> _pages = [
    (title: 'Your life, as a valley', text: 'You stand at today. Your years run back from your feet, all the way to the day you were born.'),
    (title: 'Walk back through it', text: 'Drag slowly, or tap the arrows, to go one memory at a time. Flick, or hold an arrow, and the years rush past.'),
    (title: 'Nobody walks alone', text: 'Everyone in your life has a path beside yours. From above, tap a name to see only what you shared.'),
    (title: 'What you write grows', text: 'Each entry plants a field, coloured by how you felt. Mark a big day and something stands there, visible from years away.'),
    (title: 'Still your diary', text: 'Photos, people, search, Talk and backups all work here, and your entries stay exactly as they are. Switch back in Settings whenever you like.'),
  ];

  final _view = SceneViewController(), _pager = PageController();
  ValleyWorld? _world;
  Eye? _eye;
  late final Motion _m = Motion(this, _moved, onStep: () {});
  late final _up = AnimationController(vsync: this, duration: const Duration(milliseconds: 1700))..addListener(_moved);
  Timer? _walk;
  var _page = 0, _shown = false;

  @override
  void initState() {
    super.initState();
    ValleyGate.state.addListener(_ready);
    // Asked for by hand: worth another try, whatever happened before.
    final s = ValleyGate.state.value;
    WidgetsBinding.instance.addPostFrameCallback((_) => s == ValleyState.crashed || s == ValleyState.unsupported ? ValleyGate.again() : ValleyGate.start());
    _ready();
  }

  void _ready() {
    if (ValleyGate.state.value == ValleyState.ready && _world == null) {
      final w = _world = ValleyWorld(ValleyMap.of(_family), const Look(Hour.dusk), onReady: _landed);
      _eye = Eye(w, _m);
      _m
        ..count = w.stops.length
        ..jump(0);
      WidgetsBinding.instance.addPostFrameCallback((_) => _moved());
    }
    if (mounted) setState(() {});
  }

  bool _warm = false, _dirty = true;
  late PerspectiveCamera _cam;
  void _warming(WarmUpProgress p) {
    if (!p.done || _warm) return;
    _warm = true;
    _landed();
  }

  void _landed() {
    if (!mounted) return;
    if (!_shown && _warm && _world!.ready(_world!.map.todayZ)) {
      _shown = true;
      ValleyGate.drawn();
    }
    WidgetsBinding.instance
      ..addPostFrameCallback((_) => _moved())
      ..scheduleFrame();
  }

  void _moved() {
    if (!mounted || _world == null) return;
    _dirty = true;
    setState(() {});
  }

  /// Still, and clear.
  final _air = Air();

  /// Once a frame, however much moved.
  void _draw(ValleyWorld w) {
    _dirty = false;
    _cam = (_eye!..up = _up.value).camera;
    w
      ..feel(_air, w.zAt(_m.u), ease(_up.value))
      ..draw(
        w.zAt(_m.u),
        _cam.position,
        up: ease(_up.value),
        focus: w.stops[_m.u.round().clamp(0, w.stops.length - 1)].memory,
        focused: _m.calm * (1 - (_m.u - _m.u.round()).abs() * 2).clamp(0.0, 1.0),
      );
    _view.requestFrame();
  }

  /// Each page shows what it says.
  void _turned(int page) {
    HapticFeedback.selectionClick();
    setState(() => _page = page);
    final w = _world;
    if (w == null) return;
    _walk?.cancel();
    final still = MediaQuery.disableAnimationsOf(context);
    void go(double to) => still ? _m.jump(to) : _m.goTo(to, slow: true);
    _up.animateTo(page == 2 ? 1 : 0, duration: still ? Duration.zero : null, curve: Curves.easeInOutSine);
    switch (page) {
      case 1:
        go(1);
        if (still) break;
        _walk = Timer.periodic(const Duration(milliseconds: 1900), (t) => t.tick > 4 ? t.cancel() : _m.step(1));
      case 2:
        go(3);
      case 3:
        // Standing just before the wedding, with the arch ahead.
        final i = w.stops.indexWhere((s) => s.memory?.big == Big.arch);
        go((i - 1).clamp(0, w.stops.length - 1).toDouble());
      default:
        go(0);
    }
    _moved();
  }

  void _next() {
    if (_page == _pages.length - 1) return Navigator.pop(context, true);
    MediaQuery.disableAnimationsOf(context) ? _pager.jumpToPage(_page + 1) : _pager.nextPage(duration: const Duration(milliseconds: 420), curve: Curves.easeOutCubic);
  }

  @override
  void dispose() {
    ValleyGate.state.removeListener(_ready);
    ValleyGate.steady();
    _walk?.cancel();
    _m.dispose();
    _up.dispose();
    _pager.dispose();
    _world?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.viewPaddingOf(context), w = _world, state = ValleyGate.state.value, last = _page == _pages.length - 1;
    if (w != null && _dirty) _draw(w);
    final cannot = state == ValleyState.unsupported || state == ValleyState.crashed;
    return Scaffold(
      backgroundColor: dark,
      body: Stack(
        children: [
          if (w != null)
            Positioned.fill(
              child: ExcludeSemantics(
                child: AnimatedOpacity(
                  opacity: _shown ? 1 : 0,
                  duration: const Duration(milliseconds: 900),
                  child: RepaintBoundary(
                    child: SceneView(
                      w.scene,
                      renderMode: SceneRenderMode.onDemand,
                      controller: _view,
                      // As in the valley itself: never more than one.
                      settleFrames: 1,
                      cameraBuilder: (_) => _cam,
                      warmUp: true,
                      warmUpExtraNodes: w.samples,
                      onWarmUpProgress: _warming,
                    ),
                  ),
                ),
              ),
            ),
          // In a layer of their own: names come and go, and what's after them
          // in the list must keep its place.
          Positioned.fill(key: const ValueKey('names'), child: Stack(children: [if (w != null && _up.value > .8) ..._names(context, (_up.value - .8) * 5)])),
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: const [0, .18, .42, .66, 1],
                    colors: [dark.withValues(alpha: .4), dark.withValues(alpha: 0), dark.withValues(alpha: 0), dark.withValues(alpha: .82), dark.withValues(alpha: .97)],
                  ),
                ),
              ),
            ),
          ),
          if (cannot)
            _cannot(state, pad)
          else ...[
            Positioned.fill(
              key: const ValueKey('pages'),
              child: PageView.builder(
                controller: _pager,
                onPageChanged: _turned,
                itemCount: _pages.length,
                itemBuilder: (context, i) => SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(28, 80, 28, 128),
                    child: Align(
                      alignment: Alignment.bottomLeft,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 520),
                        child: SingleChildScrollView(
                          reverse: true,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(_pages[i].title, style: Txt.serif(34, color: cream, height: 1.15)),
                              const SizedBox(height: 12),
                              Text(_pages[i].text, style: Txt.sans(16, color: cream, height: 1.5)),
                              if (i == _pages.length - 1) ...[
                                const SizedBox(height: 14),
                                Text('It’s an experiment: it uses more battery, and older phones may find it heavy.', style: Txt.sans(14, color: cream.withValues(alpha: .78), height: 1.45)),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              left: 28,
              right: 20,
              bottom: pad.bottom + 34,
              child: Row(
                children: [
                  Semantics(
                    label: 'Page ${_page + 1} of ${_pages.length}',
                    child: Row(
                      children: [
                        for (var i = 0; i < _pages.length; i++)
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 260),
                            margin: const EdgeInsets.only(right: 7),
                            width: i == _page ? 22 : 7,
                            height: 7,
                            decoration: BoxDecoration(color: i == _page ? flame : cream.withValues(alpha: .35), borderRadius: BorderRadius.circular(4)),
                          ),
                      ],
                    ),
                  ),
                  const Spacer(),
                  ValleyPill(last ? (widget.again ? 'Back to my valley' : 'Open my valley') : 'Next', last && state != ValleyState.ready ? null : _next, strong: true),
                ],
              ),
            ),
          ],
          Positioned(
            top: pad.top + 12,
            right: 16,
            child: widget.again || cannot
                ? ValleyRound(icon: FluentIcons.dismiss_24_regular, label: 'Close', onTap: () => Navigator.pop(context))
                : ValleyPill('Not now', () => Navigator.pop(context, false)),
          ),
        ],
      ),
    );
  }

  Widget _cannot(ValleyState state, EdgeInsets pad) => Positioned(
    left: 28,
    right: 28,
    bottom: pad.bottom + 34,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Not on this phone, sorry', style: Txt.serif(30, color: cream, height: 1.2)),
        const SizedBox(height: 12),
        Text('The valley is drawn in 3D, and this phone’s graphics can’t do it. Your diary carries on as it is.', style: Txt.sans(16, color: cream, height: 1.5)),
        const SizedBox(height: 24),
        ValleyPill('Back to settings', () => Navigator.pop(context, false), strong: true),
      ],
    ),
  );

  /// From above, the made-up family's names on their paths.
  List<Widget> _names(BuildContext context, double k) {
    final size = MediaQuery.sizeOf(context), lens = Lens(_cam, size), w = _world!, z = w.zAt(_m.u), used = <Rect>[], out = <Widget>[];
    for (final p in _people) {
      final t = w.map.trailOf[p.$1];
      if (t == null) continue;
      for (var at = z + 2; at > z - 60; at -= 3) {
        if (at > t.z1 || at < t.z0) continue;
        final x = t.at(at), s = lens.at(x, w.map.ground(x, at) + .3, at);
        if (s == null || s.dy > size.height * .55) continue;
        if (s.dy < 110) break;
        final r = Rect.fromCenter(center: Offset(s.dx.clamp(50, size.width - 50), s.dy), width: 28.0 + p.$2.length * 9, height: 32);
        if (used.any((u) => u.overlaps(r))) continue;
        used.add(r);
        out.add(
          Positioned.fromRect(
            rect: r,
            child: Opacity(
              opacity: k.clamp(0, 1),
              child: DecoratedBox(
                decoration: BoxDecoration(color: const Color(0xD91A1030), borderRadius: BorderRadius.circular(16)),
                child: Center(child: Text(p.$2, style: Txt.sans(14, color: p.$3, weight: FontWeight.w600))),
              ),
            ),
          ),
        );
        break;
      }
    }
    return out;
  }

  final _family = sampleValley();
  late final List<(String, String, Color)> _people = [for (final p in _family.people) if (!p.isYou) (p.id, p.name, p.color)];
}
