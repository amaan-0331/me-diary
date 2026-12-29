import 'dart:async';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// The valley's own colours for what's written over it.
const cream = Color(0xFFFFF3E2), dark = Color(0xFF1A1030), plum = Color(0xFF3D2F58), flame = Color(0xFFFFC98A), onFlame = Color(0xFF2B1736);

/// Something to press, over the land.
class ValleyPill extends StatelessWidget {
  const ValleyPill(this.label, this.onTap, {super.key, this.strong = false, this.icon});

  final String label;
  final VoidCallback? onTap;
  final bool strong;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: Material(
      color: strong ? flame : plum.withValues(alpha: .84),
      shape: const StadiumBorder(),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(horizontal: 17),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[Icon(icon, size: 18, color: strong ? onFlame : cream), const SizedBox(width: 7)],
              Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: Txt.sans(15, color: strong ? onFlame : cream, weight: FontWeight.w600))),
            ],
          ),
        ),
      ),
    ),
  );
}

class ValleyRound extends StatelessWidget {
  const ValleyRound({super.key, required this.icon, required this.label, required this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    label: label,
    button: true,
    child: Material(
      color: plum.withValues(alpha: .84),
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox.square(dimension: 48, child: Icon(icon, color: cream, size: 22)),
      ),
    ),
  );
}

/// Up goes further back, down comes towards today. A tap is one memory; held,
/// they walk and then run.
class Steps extends StatefulWidget {
  const Steps({super.key, required this.onStep, required this.onHold, required this.canBack, required this.canOn, this.color});

  final void Function(int) onStep;
  final void Function(double) onHold;
  final bool canBack, canOn;

  /// Under it, when it isn't over the valley.
  final Color? color;

  @override
  State<Steps> createState() => _StepsState();
}

class _StepsState extends State<Steps> {
  Timer? _wait;
  bool _running = false;

  void _press(int way) {
    HapticFeedback.selectionClick();
    widget.onStep(way);
    _wait?.cancel();
    _wait = Timer(const Duration(milliseconds: 380), () {
      _running = true;
      widget.onHold(way.toDouble());
    });
  }

  void _lift() {
    _wait?.cancel();
    if (_running) widget.onHold(0);
    _running = false;
  }

  @override
  void dispose() {
    // Gone while held (a page opened over it): stop walking all the same.
    _lift();
    super.dispose();
  }

  Widget _half(IconData icon, String label, int way, bool can) => Semantics(
    button: true,
    enabled: can,
    label: label,
    onTap: can ? () => widget.onStep(way) : null,
    child: Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: can ? (_) => _press(way) : null,
      onPointerUp: (_) => _lift(),
      onPointerCancel: (_) => _lift(),
      // Claims the touch, so holding it never walks the valley as well.
      child: GestureDetector(
        excludeFromSemantics: true,
        onVerticalDragStart: (_) {},
        onTap: () {},
        child: SizedBox(width: 52, height: 56, child: Icon(icon, color: cream.withValues(alpha: can ? 1 : .35), size: 24)),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(color: widget.color ?? plum.withValues(alpha: .84), borderRadius: BorderRadius.circular(26)),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _half(FluentIcons.chevron_up_24_regular, 'Later memory', -1, widget.canOn),
        _half(FluentIcons.chevron_down_24_regular, 'Earlier memory', 1, widget.canBack),
      ],
    ),
  );
}

/// A meteor over the valley, for someone who writes most days: once across.
class Meteor extends StatefulWidget {
  const Meteor({super.key, required this.onDone});

  final VoidCallback onDone;

  @override
  State<Meteor> createState() => _MeteorState();
}

class _MeteorState extends State<Meteor> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1500))
    ..forward().whenComplete(() {
      if (mounted) widget.onDone();
    });

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(child: CustomPaint(size: Size.infinite, painter: _MeteorPainter(_c)));
}

class _MeteorPainter extends CustomPainter {
  _MeteorPainter(this.a) : super(repaint: a);

  final Animation<double> a;

  @override
  void paint(Canvas canvas, Size size) {
    final t = Curves.easeInOut.transform(a.value), show = (a.value < .2 ? a.value / .2 : 1 - (a.value - .2) / .8).clamp(0.0, 1.0);
    final from = Offset(size.width * .9, size.height * .1), to = Offset(size.width * .22, size.height * .27);
    final head = Offset.lerp(from, to, t)!, tail = Offset.lerp(from, to, (t - .28).clamp(0, 1))!;
    if ((head - tail).distance < 1) return;
    canvas.drawLine(
      tail,
      head,
      Paint()
        ..strokeWidth = 2.4
        ..strokeCap = StrokeCap.round
        ..shader = LinearGradient(colors: [cream.withValues(alpha: 0), cream.withValues(alpha: show)], begin: Alignment.topRight, end: Alignment.bottomLeft).createShader(Rect.fromPoints(tail, head)),
    );
    canvas.drawCircle(head, 7, Paint()..color = flame.withValues(alpha: show * .5)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7));
    canvas.drawCircle(head, 2, Paint()..color = cream.withValues(alpha: show));
  }

  @override
  bool shouldRepaint(_MeteorPainter old) => false;
}
