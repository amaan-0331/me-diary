import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../model.dart';
import '../theme.dart';
import 'sky.dart';

/// Whether the lab app shows Flutter's frame-time bars.
final skyLabPerf = ValueNotifier(false);

/// A bench for the sky: drag it about, play through the years, call its rare
/// moments, and tune it, with stand-in lines in front at full speed so the
/// parallax and the legibility can be judged. Run with
/// `flutter run --profile -t lib/sky_lab.dart`.
class SkyLab extends StatefulWidget {
  const SkyLab({super.key});

  @override
  State<SkyLab> createState() => _SkyLabState();
}

class _SkyLabState extends State<SkyLab> with SingleTickerProviderStateMixin {
  final _sky = SkyController();
  late final Ticker _play;
  Duration _last = Duration.zero;

  bool _day = false, _lines = true, _glints = true, _panel = true;
  double _parallax = 1, _brightness = 1, _density = 1;

  Axis? _axis;
  Offset _acc = Offset.zero;

  @override
  void initState() {
    super.initState();
    _play = createTicker((elapsed) {
      final dt = math.min(.05, (elapsed - _last).inMicroseconds / 1e6);
      _last = elapsed;
      // Lines plays at 34 px a second at the usual zoom.
      _sky.at += Offset(0, 34 * dt);
    });
  }

  @override
  void dispose() {
    _play.dispose();
    _sky.dispose();
    super.dispose();
  }

  void _togglePlay() => setState(() {
    if (_play.isActive) {
      _play.stop();
    } else {
      _last = Duration.zero;
      _play.start();
    }
  });

  // One way per drag, like Lines: through time or sideways.
  void _drag(Offset d) {
    if (_axis == null) {
      _acc += d;
      if (_acc.distance < 8) return;
      _axis = _acc.dx.abs() > _acc.dy.abs() ? Axis.horizontal : Axis.vertical;
      d = _acc;
    }
    _sky.at += _axis == Axis.horizontal ? Offset(d.dx, 0) : Offset(0, d.dy);
  }

  @override
  Widget build(BuildContext context) {
    final mood = _day ? SkyMood.day : SkyMood.night;
    return Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanStart: (_) {
              _axis = null;
              _acc = Offset.zero;
            },
            onPanUpdate: (d) => _drag(d.delta),
            onDoubleTap: () => setState(() => _panel = !_panel),
            child: Stack(
              children: [
                Positioned.fill(
                  child: Sky(controller: _sky, mood: mood, glints: _glints, parallax: _parallax, brightness: _brightness, density: _density),
                ),
                if (_lines)
                  Positioned.fill(
                    child: RepaintBoundary(child: CustomPaint(painter: _StandIn(_sky, _day))),
                  ),
              ],
            ),
          ),
        ),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 16, 0),
            child: Text('SKY LAB', style: Txt.caps(size: 13, color: _day ? const Color(0xFF6B655C) : Tone.sub)),
          ),
        ),
        if (_panel) Positioned(left: 0, right: 0, bottom: 0, child: _controls(context)),
      ],
    );
  }

  Widget _controls(BuildContext context) {
    Widget toggle(String label, bool on, VoidCallback tap) => Padding(
      padding: const EdgeInsets.only(right: 6, bottom: 6),
      child: FilterChip(label: Text(label), selected: on, onSelected: (_) => tap(), showCheckmark: false),
    );
    Widget slider(String label, double v, double min, double max, ValueChanged<double> set) => Row(
      children: [
        SizedBox(
          width: 84,
          child: Text(label, style: Txt.sans(13, color: Tone.sub)),
        ),
        Expanded(
          child: Slider(value: v, min: min, max: max, onChanged: (x) => setState(() => set(x))),
        ),
        SizedBox(
          width: 40,
          child: Text('${v.toStringAsFixed(2)}×', style: Txt.sans(12, color: Tone.faint)),
        ),
      ],
    );
    return Material(
      color: Tone.card.withValues(alpha: .94),
      borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 12, 12, 8 + MediaQuery.paddingOf(context).bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              children: [
                toggle(_day ? 'Day' : 'Night', true, () => setState(() => _day = !_day)),
                toggle('Lines', _lines, () => setState(() => _lines = !_lines)),
                toggle('Glints', _glints, () => setState(() => _glints = !_glints)),
                ValueListenableBuilder(valueListenable: skyLabPerf, builder: (context, on, _) => toggle('Frame times', on, () => skyLabPerf.value = !on)),
              ],
            ),
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonal(onPressed: _togglePlay, child: Text(_play.isActive ? 'Pause' : 'Play')),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.tonal(onPressed: _sky.glint, child: const Text('Glint')),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton(onPressed: _sky.wish, child: Text(_day ? 'Seed' : 'Meteor')),
                ),
              ],
            ),
            const SizedBox(height: 4),
            slider('Parallax', _parallax, 0, 3, (x) => _parallax = x),
            slider('Brightness', _brightness, .3, 2, (x) => _brightness = x),
            slider('Density', _density, .3, 2, (x) => _density = x),
            Text('Drag to move · double-tap to hide this', style: Txt.sans(12, color: Tone.faint)),
          ],
        ),
      ),
    );
  }
}

/// Stand-in lines at full speed: year rules, the now row, a few people and
/// their names on page-coloured backings, as Lines draws them.
class _StandIn extends CustomPainter {
  _StandIn(this.sky, this.day) : super(repaint: sky);

  final SkyController sky;
  final bool day;

  static const _people = [('Mum', -2, 38.0), ('Dad', -1, 30.0), ('You', 0, 22.0), ('Yusuf', 1, 9.0), ('Maya', 2, 2.0), ('Idris', -3, 19.0), ('Adam', 3, 13.0)];

  @override
  void paint(Canvas canvas, Size size) {
    const ppy = 26.0, axisW = 46.0, gap = 46.0;
    final ink = day ? const Color(0xFF2B2722) : Tone.text;
    final page = Sky.base(day ? SkyMood.day : SkyMood.night);
    final at = sky.at, nowY = (size.height * .3).roundToDouble();
    final cx = axisW + (size.width - axisW) / 2 + at.dx;

    final rule = Paint();
    final shift = (nowY + at.dy) % ppy, base = ((nowY + at.dy) / ppy).floor();
    for (var y = shift - ppy, i = base + 1; y < size.height; y += ppy, i--) {
      rule.color = ink.withValues(alpha: i % 5 == 0 ? .07 : .03);
      canvas.drawRect(Rect.fromLTWH(axisW, y.roundToDouble(), size.width - axisW, 1), rule);
    }

    for (final (name, lane, years) in _people) {
      final x = cx + lane * gap;
      final color = name == 'You' ? Tone.amber : personColors[(lane + 3) % personColors.length].$1;
      final line = Paint()
        ..color = color
        ..strokeWidth = name == 'You' ? 3 : 2;
      // Each line starts where they arrived, [years] before the top of the
      // lab's time, and runs on up the page.
      final start = nowY + at.dy + years * ppy;
      if (start > -10) canvas.drawLine(Offset(x, -10), Offset(x, math.min(size.height + 10, start)), line);
      canvas.drawCircle(Offset(x, start), 4, Paint()..color = page);
      canvas.drawCircle(
        Offset(x, start),
        4,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6,
      );
      final tp = TextPainter(
        text: TextSpan(
          text: name,
          style: Txt.sans(12, color: name == 'You' ? Tone.amber : ink.withValues(alpha: .85), weight: FontWeight.w500),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final ly = nowY + 10;
      canvas.drawRect(Rect.fromLTWH(x + 5, ly, tp.width + 6, 15), Paint()..color = page.withValues(alpha: .8));
      tp.paint(canvas, Offset(x + 8, ly + (15 - tp.height) / 2));
    }

    canvas.drawRect(Rect.fromLTWH(axisW, nowY, size.width - axisW, 1), Paint()..color = Tone.amber.withValues(alpha: .45));
    canvas.drawRect(Rect.fromLTWH(axisW, 0, 1, size.height), Paint()..color = ink.withValues(alpha: .08));
  }

  @override
  bool shouldRepaint(_StandIn old) => old.day != day || old.sky != sky;
}
