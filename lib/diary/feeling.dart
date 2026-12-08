import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'model.dart';
import 'sheets.dart';
import 'theme.dart';
import 'widgets.dart';

/// Draws the feeling field: the four corner colours melting into the page,
/// a faint cross, and the dot where a feeling sits.
class _FieldPainter extends CustomPainter {
  const _FieldPainter({this.spot, this.strength = .5, this.cross = true, this.dot = 11, this.glow = true});

  final Offset? spot;

  /// How strongly the corners show, 0 to 1.
  final double strength;
  final bool cross;
  final double dot;
  final bool glow;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(rect, Paint()..color = Tone.page);
    final r = size.width * .88;
    for (final c in Corner.values) {
      final at = Offset((c.x + 1) / 2 * size.width, (1 - c.y) / 2 * size.height);
      final corner = Offset(at.dx < size.width / 2 ? 0 : size.width, at.dy < size.height / 2 ? 0 : size.height);
      canvas.drawRect(
        rect,
        Paint()..shader = RadialGradient(colors: [c.color.withValues(alpha: strength), c.color.withValues(alpha: 0)]).createShader(Rect.fromCircle(center: corner, radius: r)),
      );
    }
    if (cross) {
      final line = Paint()
        ..color = Tone.text.withValues(alpha: .08)
        ..strokeWidth = 1;
      canvas.drawLine(Offset(size.width / 2, 0), Offset(size.width / 2, size.height), line);
      canvas.drawLine(Offset(0, size.height / 2), Offset(size.width, size.height / 2), line);
    }
    final s = spot;
    if (s == null) return;
    final p = Offset((s.dx + 1) / 2 * size.width, (1 - s.dy) / 2 * size.height);
    if (glow) {
      canvas.drawCircle(p, dot * 2, Paint()
        ..color = feelingColor(s.dx, s.dy).withValues(alpha: .7)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, dot));
      canvas.drawCircle(p, dot + 5, Paint()..color = Colors.white.withValues(alpha: .18));
    }
    canvas.drawCircle(p, dot, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(_FieldPainter old) => old.spot != spot || old.strength != strength;
}

/// A tiny feeling field with the dot where an entry sat: shown beside the
/// words in lists and on an entry.
class FeelingBadge extends StatelessWidget {
  const FeelingBadge(this.x, this.y, {super.key, this.size = 13});

  FeelingBadge.of(Feeling f, {Key? key, double size = 13}) : this(f.x, f.y, key: key, size: size);

  final double x, y;
  final double size;

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(size * .28),
        child: CustomPaint(
          size: Size.square(size),
          painter: _FieldPainter(spot: Offset(x, y), strength: .85, cross: false, dot: size * .16, glow: false),
        ),
      );
}

/// The words of a feeling with its badge: "▣ Grateful, Nostalgic".
class FeelingLabel extends StatelessWidget {
  const FeelingLabel(this.feeling, {super.key, this.style});

  final Feeling feeling;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          FeelingBadge.of(feeling),
          const SizedBox(width: 6),
          Flexible(child: Text(feeling.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: style ?? Txt.sans(13, color: Tone.sub))),
        ],
      );
}

/// "Fairly light, lots of energy".
String describeSpot(double x, double y) {
  final a = x.abs();
  final light = a < .15 ? 'Neither heavy nor light' : '${a < .5 ? 'A little' : a < .8 ? 'Fairly' : 'Very'} ${x > 0 ? 'light' : 'heavy'}';
  final energy = y >= .5
      ? 'lots of energy'
      : y >= .15
          ? 'some energy'
          : y > -.15
              ? 'steady energy'
              : y > -.5
                  ? 'low energy'
                  : 'very low energy';
  return '$light, $energy';
}

/// The field you drag a feeling around. Claims the pointer at once, so
/// dragging inside it never drags the sheet or scrolls.
class FeelingField extends StatelessWidget {
  const FeelingField({super.key, required this.spot, required this.onChanged});

  final Offset? spot;
  final ValueChanged<Offset> onChanged;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) {
          final side = box.maxWidth;
          void at(Offset local) => onChanged(Offset(
                (local.dx / side * 2 - 1).clamp(-1.0, 1.0),
                (1 - local.dy / side * 2).clamp(-1.0, 1.0),
              ));
          final label = Txt.caps(color: Tone.text.withValues(alpha: .6), size: 10.5);
          return Semantics(
            label: 'Feeling field',
            value: spot == null ? 'Nothing placed' : describeSpot(spot!.dx, spot!.dy),
            hint: 'Or pick a word below',
            child: RawGestureDetector(
              gestures: {EagerGestureRecognizer: GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(EagerGestureRecognizer.new, (_) {})},
              child: Listener(
                onPointerDown: (e) => at(e.localPosition),
                onPointerMove: (e) => at(e.localPosition),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(20),
                  child: CustomPaint(
                    painter: _FieldPainter(spot: spot),
                    child: SizedBox.square(
                      dimension: side,
                      child: Stack(
                        children: [
                          Positioned(top: 10, left: 0, right: 0, child: Text('MORE ENERGY', textAlign: TextAlign.center, style: label)),
                          Positioned(bottom: 10, left: 0, right: 0, child: Text('LESS ENERGY', textAlign: TextAlign.center, style: label)),
                          Positioned(left: 12, top: side / 2 - 22, child: Text('HEAVY', style: label)),
                          Positioned(right: 12, top: side / 2 - 22, child: Text('LIGHT', style: label)),
                          if (spot == null)
                            Positioned(
                              top: side / 2 + 14,
                              left: 0,
                              right: 0,
                              child: Text('Touch where it sits',
                                  textAlign: TextAlign.center, style: Txt.sans(14, color: Tone.text.withValues(alpha: .75), weight: FontWeight.w500)),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      );
}

// The sheet ----------------------------------------------------------------

/// Null when dismissed; `(null)` to clear.
Future<(Feeling?,)?> pickFeeling(BuildContext context, Feeling? current) => showSheet(context, _FeelingSheet(current: current));

class _FeelingSheet extends StatefulWidget {
  const _FeelingSheet({this.current});

  final Feeling? current;

  @override
  State<_FeelingSheet> createState() => _FeelingSheetState();
}

class _FeelingSheetState extends State<_FeelingSheet> {
  late Offset? _spot = widget.current == null ? null : Offset(widget.current!.x, widget.current!.y);
  late final List<String> _on = [...?widget.current?.words];
  bool _more = false;
  final _q = TextEditingController();
  final _focus = FocusNode();

  /// Before anything is placed: a couple of words from each corner.
  static const _starters = ['Joyful', 'Excited', 'Calm', 'Grateful', 'Anxious', 'Frustrated', 'Tired', 'Sad'];

  @override
  void dispose() {
    _q.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _move(Offset to) {
    final was = _spot;
    if (was == null || Corner.of(was.dx, was.dy) != Corner.of(to.dx, to.dy)) HapticFeedback.selectionClick();
    setState(() => _spot = to);
  }

  void _toggle(String word) {
    setState(() {
      if (_on.remove(word)) return;
      if (_on.length >= Feeling.maxWords) return;
      _on.add(word);
      // A word picked before the field puts the dot where that word sits.
      if (_spot == null) {
        final (x, y) = feelingWords[word] ?? (0.0, 0.0);
        _spot = Offset(x, y);
      }
    });
  }

  void _add(String word) {
    if (_on.length >= Feeling.maxWords) return;
    _toggle(word);
    _q.clear();
    setState(() {});
  }

  Color _colorOf(String word) {
    final p = feelingWords[word];
    if (p != null) return feelingColor(p.$1, p.$2);
    final s = _spot;
    return s == null ? Tone.sub : feelingColor(s.dx, s.dy);
  }

  Widget _chip(String word) {
    final on = _on.contains(word);
    final full = !on && _on.length >= Feeling.maxWords;
    return Opacity(
      opacity: full ? .4 : 1,
      child: Pill(
        filled: false,
        selected: on,
        height: 36,
        padding: const EdgeInsets.only(left: 11, right: 14),
        onTap: full ? null : () => _toggle(word),
        child: Row(mainAxisSize: MainAxisSize.min, children: [Dot(_colorOf(word), size: 8, glow: on), const SizedBox(width: 7), Text(word)]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final spot = _spot;
    final near = spot == null ? _starters : wordsNear(spot.dx, spot.dy, count: 8);
    final shown = [..._on, for (final w in near) if (!_on.contains(w)) w];
    final q = _q.text.trim();
    final ql = q.toLowerCase();
    final found = [
      for (final w in feelingWords.keys)
        if (!shown.contains(w) && (ql.isEmpty || w.toLowerCase().contains(ql))) w,
    ];
    final exact = feelingWords.keys.any((w) => w.toLowerCase() == ql) || _on.any((w) => w.toLowerCase() == ql);
    final side = math.min(MediaQuery.sizeOf(context).width - 40, 340.0);

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .92),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SheetHandle(),
          sheetTitle('How did it feel?', spot == null ? 'Place it on the field, or start from a word.' : describeSpot(spot.dx, spot.dy)),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(child: SizedBox(width: side, child: FeelingField(spot: spot, onChanged: _move))),
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      Expanded(child: Text(spot == null ? 'OR START FROM A WORD' : 'WORDS NEAR IT', style: Txt.caps())),
                      Text(_on.isEmpty ? 'Up to ${Feeling.maxWords}, if you like' : '${_on.length} of ${Feeling.maxWords}', style: Txt.sans(12.5, color: Tone.faint)),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final w in shown) _chip(w),
                      if (!_more)
                        Pill(
                          filled: false,
                          height: 36,
                          onTap: () {
                            setState(() => _more = true);
                            WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
                          },
                          child: Text('Other words…', style: Txt.sans(14, color: Tone.sub)),
                        ),
                    ],
                  ),
                  if (_more) ...[
                    const SizedBox(height: 14),
                    SearchField(controller: _q, focusNode: _focus, hint: 'Find a word, or type your own', onChanged: (_) => setState(() {})),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        if (q.isNotEmpty && !exact)
                          Pill(
                            filled: false,
                            height: 36,
                            onTap: _on.length >= Feeling.maxWords ? null : () => _add(_capital(q)),
                            child: Text('Add “${_capital(q)}”', style: Txt.sans(14, color: Tone.amber, weight: FontWeight.w500)),
                          ),
                        for (final w in found) _chip(w),
                      ],
                    ),
                  ],
                  const SizedBox(height: 8),
                ],
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(20, 12, 20, 16 + MediaQuery.viewPaddingOf(context).bottom),
            child: Row(
              children: [
                Expanded(
                  child: widget.current == null
                      ? BigButton(label: 'Cancel', primary: false, onTap: () => Navigator.pop(context))
                      : BigButton(label: 'Remove', primary: false, onTap: () => Navigator.pop(context, (null,))),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: BigButton(
                    label: 'Done',
                    onTap: spot == null ? null : () => Navigator.pop(context, (Feeling(spot.dx, spot.dy, [..._on]),)),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

String _capital(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
