import 'dart:math' as math;

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:material_ui/material_ui.dart';

import 'entry_page.dart';
import 'lines/edit_person_page.dart';
import 'lines/layout.dart';
import 'model.dart';
import 'store.dart';
import 'theme.dart';
import 'widgets.dart';
import 'write_page.dart';

/// One person: their line through your life, how much you've written about
/// them, and the memories you share.
class PersonPage extends StatelessWidget {
  const PersonPage({super.key, required this.id});

  final String id;

  static Route<void> route(String id) => diaryRoute((_) => PersonPage(id: id), name: '/diary/person');

  @override
  Widget build(BuildContext context) {
    final store = DiaryScope.of(context);
    final p = store.person(id);
    if (p == null) return const Scaffold();
    final lines = buildLines(store);
    final line = lines.byId[id]!;
    // Your own page is everything you've written; anyone else's, what you've
    // tagged them in.
    final mems = p.isYou ? store.entries : store.entriesWith(id);
    final nowT = lines.nowT;
    final end = line.end ?? nowT;
    // A partner or friend came into your life when you met, not when they
    // were born.
    final met = p.isYou ? null : store.metYou(id);
    // Their line on this page starts when yours does: before that they
    // weren't in your life yet.
    final axis = math.max(line.start, lines.youStart);
    final from = math.max(axis, met?.t ?? axis);
    final there = met != null
        ? 'since ${met.year}'
        : line.start <= lines.youStart + .5 && !p.isYou
            ? 'there from the start'
            : 'since ${line.start.floor()}';
    final sub = [
      if (p.isYou) 'That’s you' else store.describe(p),
      if (p.left == null) there else '${from.floor()}–${end.floor()}',
    ].join(' · ');
    final he = p.isYou ? 'you' : p.called;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
              child: Row(
                children: [
                  RoundButton(icon: FluentIcons.arrow_left_24_regular, label: 'Back', onTap: () => Navigator.maybePop(context)),
                  const Spacer(),
                  TextButton(
                    onPressed: () => Navigator.push(context, EditPersonPage.route(id)),
                    child: Text('Edit', style: Txt.sans(15, color: Tone.soft, weight: FontWeight.w500)),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                children: [
                  Row(
                    children: [
                      Container(
                        width: 60,
                        height: 60,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Color.alphaBlend(p.color.withValues(alpha: .16), Tone.page),
                          border: Border.all(color: p.color, width: 2),
                        ),
                        child: Text(p.name.isEmpty ? '?' : p.name.characters.first.toUpperCase(), style: Txt.serif(26, color: p.color, height: 1.1)),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(p.name, style: Txt.serif(30, height: 1.1)),
                            if (p.nickname case final nick?) Text('“$nick”', style: Txt.serif(17, color: p.color, height: 1.3)),
                            const SizedBox(height: 4),
                            Text(sub, style: Txt.sans(14, color: Tone.sub)),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(color: Tone.card, borderRadius: BorderRadius.circular(18)),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _MiniLine(line: line, from: axis, now: nowT, met: met?.t, memories: [for (final e in mems) e.t]),
                        const SizedBox(height: 10),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text('${axis.floor()}', style: Txt.sans(12, color: Tone.faint)),
                            Text(line.end == null ? 'Now' : '${line.end!.floor()}', style: Txt.sans(12, color: Tone.faint)),
                          ],
                        ),
                        const SizedBox(height: 6),
                        const Divider(color: Tone.edge),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            _Stat(_span(end - from), p.isYou ? 'so far' : 'in your life'),
                            _Stat('${mems.length}', mems.length == 1 ? 'memory' : 'memories'),
                            _Stat(mems.isEmpty ? '—' : _last(mems.first), 'last written'),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  BigButton(
                    icon: FluentIcons.edit_20_regular,
                    label: p.isYou ? 'Write something' : 'Write about ${p.called}',
                    onTap: () => Navigator.push(context, WritePage.route(withPerson: p.isYou ? null : id)),
                  ),
                  const SizedBox(height: 20),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(child: Text(p.isYou ? 'Your memories' : 'Memories together', style: Txt.sans(15, weight: FontWeight.w600))),
                      if (mems.length > 3)
                        TextButton(
                          onPressed: () {
                            DiaryScope.nav(context).go(2, browsePerson: p.isYou ? null : id);
                            Navigator.popUntil(context, (r) => r.settings.name == '/diary' || r.isFirst);
                          },
                          child: Text('See all ${mems.length}', style: Txt.sans(13, color: Tone.amber)),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  if (mems.isEmpty)
                    Container(
                      decoration: const BoxDecoration(border: Border(top: BorderSide(color: Tone.rule))),
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      child: Text(
                        p.isYou ? 'Nothing yet.' : 'Nothing written with $he yet. Tag ${p.called} in an entry and it shows up here, and on their line.',
                        style: Txt.sans(14, color: Tone.sub, height: 1.5),
                      ),
                    ),
                  for (final e in mems.take(3)) EntryTile(e, onTap: () => Navigator.push(context, EntryPage.route(e.id))),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// "3 weeks", "14 months", "24 yrs": months until two years, so someone
  /// new doesn't read as "0 yrs" or "1 yr".
  static String _span(double yrs) {
    if (yrs >= 2) return '${yrs.floor()} yrs';
    final months = (yrs * 12).floor();
    if (months >= 2) return '$months months';
    if (months == 1) return '1 month';
    final weeks = (yrs * 52).floor();
    return weeks <= 1 ? 'A week' : '$weeks weeks';
  }

  static String _last(Entry e) {
    final d = e.date.date;
    if (d == null) return e.date.label;
    final now = DateTime.now();
    final days = DateTime(now.year, now.month, now.day).difference(d).inDays;
    if (days == 0) return now.hour >= 18 ? 'Tonight' : 'Today';
    if (days == 1) return 'Yesterday';
    if (days < 7) return '$days days ago';
    if (days < 60) return '${days ~/ 7} weeks ago';
    if (days < 730) return '${days ~/ 30} months ago';
    return '${days ~/ 365} years ago';
  }
}

class _Stat extends StatelessWidget {
  const _Stat(this.value, this.label);

  final String value;
  final String label;

  @override
  Widget build(BuildContext context) => Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: Txt.sans(18, weight: FontWeight.w600)),
            const SizedBox(height: 2),
            Text(label, style: Txt.sans(12, color: Tone.sub)),
          ],
        ),
      );
}

/// Their line, left to right, with a bead for each memory and the amber
/// "now" at the end.
class _MiniLine extends StatelessWidget {
  const _MiniLine({required this.line, required this.from, required this.now, required this.memories, this.met});

  final LinePerson line;
  final double from;
  final double now;

  /// When you met: their line is dim before it.
  final double? met;
  final List<double> memories;

  @override
  Widget build(BuildContext context) => SizedBox(height: 20, child: CustomPaint(painter: _MiniPainter(this), size: Size.infinite));
}

class _MiniPainter extends CustomPainter {
  _MiniPainter(this.w);

  final _MiniLine w;

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height / 2;
    // At least a week, so someone who arrived today still gets a line.
    final span = math.max(1 / 52, w.now - w.from);
    double x(double t) => 7 + (size.width - 14) * ((t - w.from) / span).clamp(0, 1);
    canvas.drawRect(Rect.fromLTWH(0, cy - 1, size.width, 2), Paint()..color = Tone.edge);
    final a0 = x(math.max(w.line.start, w.from)), b = x(w.line.end ?? w.now);
    final a = w.met == null ? a0 : math.min(b, x(math.max(w.met!, w.from)));
    if (a > a0) {
      canvas.drawRRect(
        RRect.fromLTRBR(a0, cy - 1.5, a, cy + 1.5, const Radius.circular(1.5)),
        Paint()..color = w.line.color.withValues(alpha: .3),
      );
    }
    final rr = RRect.fromLTRBR(a, cy - 2, b, cy + 2, const Radius.circular(2));
    canvas.drawRRect(rr, Paint()
      ..color = w.line.color.withValues(alpha: .33)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5));
    canvas.drawRRect(rr, Paint()..color = w.line.color);
    // At most one bead per 14 px, so a busy line stays readable.
    // Recent ones stop just short of the amber "now" so it doesn't hide them.
    final last = w.line.end == null ? size.width - 21 : b;
    final placed = <double>[];
    for (final t in w.memories) {
      final px = math.min(x(t), last);
      if (placed.any((p) => (p - px).abs() < 14)) continue;
      placed.add(px);
      canvas.drawCircle(Offset(px, cy), 4.75, Paint()..color = Tone.card);
      canvas.drawCircle(
        Offset(px, cy),
        4.75,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5
          ..color = w.line.color,
      );
    }
    if (w.line.end == null) {
      canvas.drawCircle(Offset(size.width - 7, cy), 7, Paint()..color = Tone.amber);
      canvas.drawCircle(
        Offset(size.width - 7, cy),
        6,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = Tone.card,
      );
    } else {
      canvas.drawCircle(Offset(b, cy), 4, Paint()..color = Tone.card);
      canvas.drawCircle(
        Offset(b, cy),
        4,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..color = w.line.color.withValues(alpha: .7),
      );
    }
  }

  @override
  bool shouldRepaint(_MiniPainter old) => true;
}
