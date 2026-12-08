import 'dart:async';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../model.dart';
import '../store.dart';
import '../theme.dart';
import '../when_sheet.dart';
import '../widgets.dart';
import 'add_connection_page.dart';
import 'layout.dart';
import 'lines_page.dart';

/// Editing someone's line: name, colour, when it starts and ends, and how
/// they're connected. Changes show in the preview above as you make them
/// and are kept straight away.
class EditPersonPage extends StatefulWidget {
  const EditPersonPage({super.key, required this.id, this.isNew = false});

  final String id;

  /// Just added: an empty name means it's thrown away on leaving.
  final bool isNew;

  static Route<void> route(String id, {bool isNew = false}) =>
      diaryRoute((_) => EditPersonPage(id: id, isNew: isNew), name: '/diary/person/edit', sheet: true);

  @override
  State<EditPersonPage> createState() => _EditPersonPageState();
}

class _EditPersonPageState extends State<EditPersonPage> {
  late final DiaryStore _store;
  late final TextEditingController _name;
  late final TextEditingController _nick;
  Timer? _naming;
  bool _left = false;

  @override
  void initState() {
    super.initState();
    _store = DiaryScope.read(context);
    _name = TextEditingController(text: _store.person(widget.id)?.name ?? '');
    _nick = TextEditingController(text: _store.person(widget.id)?.nickname ?? '');
  }

  @override
  void dispose() {
    _saveName();
    if (!_left) scheduleMicrotask(_leave);
    _name.dispose();
    _nick.dispose();
    super.dispose();
  }

  void _leave() {
    if (_left) return;
    _left = true;
    final p = _store.person(widget.id);
    if (p == null || p.name.trim().isNotEmpty) return;
    if (p.nickname case final nick?) {
      // Only a nickname given: it's the name you know them by.
      _store.putPerson(p
        ..name = nick
        ..nickname = null);
    } else if (widget.isNew) {
      _store.deletePerson(p.id);
    }
  }

  Person? get _p => _store.person(widget.id);

  /// Typing saves after a pause, not on every key: each save rebuilds
  /// everything that shows this person, Lines included.
  void _nameChanged(String _) {
    _naming?.cancel();
    _naming = Timer(const Duration(milliseconds: 400), _saveName);
  }

  void _saveName() {
    _naming?.cancel();
    _naming = null;
    final p = _p;
    if (p == null) return;
    final had = (p.name, p.nickname);
    p
      ..name = _name.text.trim()
      ..setNickname(_nick.text);
    if ((p.name, p.nickname) != had) _store.putPerson(p);
  }

  void _update(void Function(Person p) f) {
    if (_naming != null) _saveName();
    final p = _p;
    if (p == null) return;
    f(p);
    _store.putPerson(p);
  }

  Future<void> _pickSince(Person p) async {
    final pick = await pickWhen(
      context,
      initial: p.since,
      title: p.isYou ? 'When were you born?' : p.sinceWord == 'Born' ? 'When was ${_nameOr(p)} born?' : 'When did you meet ${_nameOr(p)}?',
      subtitle: 'Their line starts here. A year is enough.',
      secondary: 'Not sure',
      secondaryValue: null,
      done: 'Set',
    );
    if (pick == null) return;
    _update((p) => p.since = pick.date);
  }

  Future<void> _pickLeft(Person p) async {
    final how = await showModalBottomSheet<(Left?,)>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SheetHandle(),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
              child: Text('Is ${_nameOr(p)} still in your life?', style: Txt.serif(24, height: 1.25)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: Text('A line that ends stays on your timeline, dimmed, with a ring where it stops.', style: Txt.sans(14, color: Tone.sub, height: 1.5)),
            ),
            for (final (value, label) in [(null, 'Still here'), (Left.drifted, Left.drifted.label), (Left.passed, Left.passed.label)])
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                child: _Option(label: label, on: p.left == value, onTap: () => Navigator.pop(context, (value,))),
              ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
    if (how == null || !mounted) return;
    final left = how.$1;
    if (left == null) {
      _update((p) {
        p.left = null;
        p.leftAt = null;
      });
      return;
    }
    final pick = await pickWhen(
      context,
      initial: p.leftAt ?? FuzzyDate.year(DateTime.now().year),
      title: left == Left.passed ? 'When did ${_nameOr(p)} pass away?' : 'When did you drift apart?',
      subtitle: 'Their line ends here. A year is enough.',
      secondary: 'Cancel',
      secondaryValue: p.leftAt,
      done: 'Set',
    );
    if (pick == null || !mounted) return;
    _update((p) {
      p.left = left;
      p.leftAt = pick.date ?? FuzzyDate.year(DateTime.now().year);
    });
  }

  Future<void> _connectionMenu(Person p, Connection c, Person other) async {
    // You come second: "Zaiii & you", never "you & Zaiii".
    final pair = p.isYou ? '${_nameOr(other)} & you' : '${_nameOr(p)} & ${other.isYou ? 'you' : _nameOr(other)}';
    final spans = c.kind != Kind.parent;
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SheetHandle(),
            Padding(padding: const EdgeInsets.fromLTRB(20, 16, 20, 8), child: Text(pair, style: Txt.serif(24))),
            if (spans)
              ListTile(
                leading: const Icon(FluentIcons.calendar_ltr_24_regular, color: Tone.soft),
                title: Text('Since', style: Txt.sans(15)),
                trailing: Text(c.since?.label ?? 'Not set', style: Txt.sans(14, color: Tone.sub)),
                onTap: () => Navigator.pop(context, 'since'),
              ),
            if (spans)
              ListTile(
                leading: const Icon(FluentIcons.calendar_cancel_24_regular, color: Tone.soft),
                title: Text('Until', style: Txt.sans(15)),
                trailing: Text(c.until?.label ?? 'Still connected', style: Txt.sans(14, color: Tone.sub)),
                onTap: () => Navigator.pop(context, 'until'),
              ),
            ListTile(
              leading: const Icon(FluentIcons.link_dismiss_24_regular, color: Color(0xFFF2766B)),
              title: Text('Remove connection', style: Txt.sans(15, color: const Color(0xFFF2766B))),
              onTap: () => Navigator.pop(context, 'remove'),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'since':
        final pick = await pickWhen(context, initial: c.since, title: 'Since when?', subtitle: pair, secondary: 'Not sure', secondaryValue: null, done: 'Set');
        if (pick != null) _store.putConnection(c..since = pick.date);
      case 'until':
        final pick = await pickWhen(
          context,
          initial: c.until ?? FuzzyDate.year(DateTime.now().year),
          title: 'Until when?',
          subtitle: c.kind == Kind.partner ? 'Their lines come apart here.' : pair,
          secondary: 'Still connected',
          secondaryValue: null,
          done: 'Set',
        );
        if (pick != null) _store.putConnection(c..until = pick.date);
      case 'remove':
        if (await confirm(context, title: 'Remove this connection?', body: 'Their lines stay; only the link between them goes.', action: 'Remove')) {
          _store.disconnect(c.id);
        }
    }
  }

  Future<void> _delete(Person p) async {
    if (!await confirm(
      context,
      title: 'Remove ${_nameOr(p)}?',
      body: 'Their line and connections go. Entries about them stay, without the tag.',
      action: 'Remove',
    )) {
      return;
    }
    _left = true;
    _store.deletePerson(p.id);
    if (mounted) Navigator.pop(context);
  }

  static String _nameOr(Person p) => p.isYou ? 'you' : (p.called.trim().isEmpty ? 'them' : p.called.trim());

  @override
  Widget build(BuildContext context) {
    final store = DiaryScope.of(context);
    final p = store.person(widget.id);
    if (p == null) return const Scaffold();
    final data = buildLines(store);
    final line = data.byId[p.id];
    final colors = [if (p.isYou) (youColor, 'Amber'), ...personColors];
    final conns = store.connectionsOf(p.id);
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _leave();
      },
      child: SheetScaffold(
        previewHeight: 190,
        preview: LinesPreview(data: data, focus: {p.id}, at: line?.end != null ? (line!.end! + 6).clamp(data.minT, data.nowT).toDouble() : null),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 4, 8, 0),
              child: Row(
                children: [
                  RoundButton(icon: FluentIcons.arrow_left_24_regular, label: 'Back', onTap: () => Navigator.maybePop(context)),
                  Expanded(
                    child: Text(p.name.trim().isEmpty ? 'Someone new' : p.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: Txt.serif(24, height: 1.2)),
                  ),
                  TextButton(onPressed: () => Navigator.maybePop(context), child: const Text('Done')),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: EdgeInsets.fromLTRB(20, 6, 20, 24 + MediaQuery.viewPaddingOf(context).bottom),
                children: [
                  _FieldLabel('Name'),
                  Container(
                    height: 46,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(color: Tone.page, borderRadius: BorderRadius.circular(14), border: Border.all(color: Tone.edge)),
                    child: Center(
                      child: TextField(
                        controller: _name,
                        autofocus: widget.isNew,
                        textCapitalization: TextCapitalization.words,
                        style: Txt.sans(15),
                        decoration: InputDecoration(isDense: true, hintText: 'Their name', hintStyle: Txt.sans(15, color: Tone.faint)),
                        onChanged: _nameChanged,
                      ),
                    ),
                  ),
                  if (!p.isYou) ...[
                    const SizedBox(height: 16),
                    _FieldLabel('What you call them'),
                    Container(
                      height: 46,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      decoration: BoxDecoration(color: Tone.page, borderRadius: BorderRadius.circular(14), border: Border.all(color: Tone.edge)),
                      child: Center(
                        child: TextField(
                          controller: _nick,
                          textCapitalization: TextCapitalization.words,
                          style: Txt.sans(15),
                          decoration: InputDecoration(isDense: true, hintText: 'A nickname, if you have one', hintStyle: Txt.sans(15, color: Tone.faint)),
                          onChanged: _nameChanged,
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text('Shown on their line and wherever you’ve written about them. Their full name stays on their page and in lists.',
                          style: Txt.sans(12, color: Tone.faint, height: 1.4)),
                    ),
                  ],
                  const SizedBox(height: 16),
                  _FieldLabel('Line colour'),
                  Wrap(
                    spacing: 6,
                    runSpacing: 10,
                    children: [
                      for (final (c, label) in colors)
                        Semantics(
                          selected: c == p.color,
                          button: true,
                          label: label,
                          child: GestureDetector(
                            onTap: () => _update((p) => p.color = c),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 160),
                              width: 32,
                              height: 32,
                              margin: const EdgeInsets.all(2),
                              decoration: BoxDecoration(
                                color: c,
                                shape: BoxShape.circle,
                                boxShadow: c == p.color ? [const BoxShadow(color: Tone.card, spreadRadius: 3), BoxShadow(color: c, spreadRadius: 5)] : null,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  if (!p.isYou) ...[
                    const SizedBox(height: 16),
                    _FieldLabel('In your life as'),
                    Row(
                      children: [
                        for (final g in const [PersonGroup.family, PersonGroup.friend, PersonGroup.other])
                          Expanded(
                            child: Padding(
                              padding: EdgeInsets.only(right: g == PersonGroup.other ? 0 : 6),
                              child: _Option(
                                label: switch (g) { PersonGroup.family => 'Family', PersonGroup.friend => 'Friend', _ => 'Other' },
                                on: p.group == g,
                                compact: true,
                                onTap: () => _update((p) => p.group = g),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _FieldLabel(p.sinceWord),
                            _DateField(text: p.since?.label ?? 'Not sure', muted: p.since == null, onTap: () => _pickSince(p)),
                          ],
                        ),
                      ),
                      if (!p.isYou) ...[
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _FieldLabel('Left your life'),
                              _DateField(
                                text: p.left == null ? 'Still here' : (p.leftAt?.label ?? p.left!.label),
                                muted: p.left == null,
                                onTap: () => _pickLeft(p),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    p.left == null ? 'A year is enough. Add a month or day if you know it.' : '${p.left!.label}. ${p.leftAt?.label ?? ''}',
                    style: Txt.sans(12, color: Tone.faint, height: 1.45),
                  ),
                  const SizedBox(height: 18),
                  Text('Connections', style: Txt.sans(15, weight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text('Partners twine together. Children branch off their parents.', style: Txt.sans(12, color: Tone.faint)),
                  const SizedBox(height: 4),
                  for (final c in conns)
                    if (store.person(c.other(p.id)) case final other?)
                      _ConnectionRow(
                        connection: c,
                        me: p,
                        other: other,
                        onTap: () => _connectionMenu(p, c, other),
                      ),
                  InkWell(
                    onTap: () => Navigator.push(context, AddConnectionPage.route(p.id)),
                    child: SizedBox(
                      height: 52,
                      child: Row(
                        children: [
                          CustomPaint(
                            painter: _DashedCircle(),
                            child: const SizedBox(width: 28, height: 28, child: Icon(FluentIcons.add_16_regular, size: 16, color: Tone.amber)),
                          ),
                          const SizedBox(width: 12),
                          Text('Add connection', style: Txt.sans(15, color: Tone.amber, weight: FontWeight.w600)),
                        ],
                      ),
                    ),
                  ),
                  if (!p.isYou) ...[
                    const SizedBox(height: 18),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: () => _delete(p),
                        icon: const Icon(FluentIcons.delete_20_regular, size: 18, color: Color(0xFFF2766B)),
                        label: Text('Remove ${_nameOr(p)} from your lines', style: Txt.sans(14, color: const Color(0xFFF2766B), weight: FontWeight.w500)),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) =>
      Padding(padding: const EdgeInsets.only(bottom: 6), child: Text(text, style: Txt.sans(13, color: Tone.sub, weight: FontWeight.w600)));
}

class _DateField extends StatelessWidget {
  const _DateField({required this.text, required this.onTap, this.muted = false});

  final String text;
  final VoidCallback onTap;
  final bool muted;

  @override
  Widget build(BuildContext context) => Material(
        color: Tone.page,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: const BorderSide(color: Tone.edge)),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Container(
            height: 46,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            alignment: Alignment.centerLeft,
            child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: Txt.sans(15, color: muted ? Tone.faint : Tone.text)),
          ),
        ),
      );
}

class _Option extends StatelessWidget {
  const _Option({required this.label, required this.on, required this.onTap, this.compact = false});

  final String label;
  final bool on;
  final VoidCallback onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) => Semantics(
        selected: on,
        button: true,
        child: Material(
          color: on ? Tone.amberWash : Tone.page,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(compact ? 12 : 14), side: BorderSide(color: on ? Tone.amber : Tone.edge, width: on ? 1.5 : 1)),
          child: InkWell(
            borderRadius: BorderRadius.circular(compact ? 12 : 14),
            onTap: onTap,
            child: Container(
              height: compact ? 42 : 52,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              alignment: compact ? Alignment.center : Alignment.centerLeft,
              child: Text(label, style: Txt.sans(compact ? 14 : 15, color: on ? Tone.amber : Tone.soft, weight: on ? FontWeight.w600 : FontWeight.w500)),
            ),
          ),
        ),
      );
}

/// "Partner of Dad · Since 1996", with a little drawing of how their lines
/// meet.
class _ConnectionRow extends StatelessWidget {
  const _ConnectionRow({required this.connection, required this.me, required this.other, required this.onTap});

  final Connection connection;
  final Person me;
  final Person other;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = connection;
    final iAmA = c.a == me.id;
    final name = other.isYou ? 'You' : other.called;
    final (text, glyph) = switch (c.kind) {
      Kind.partner => ('Partner of $name', ConnectionGlyph.partner(me.color, other.color)),
      Kind.parent => iAmA
          ? ('Parent of $name', ConnectionGlyph.branch(me.color, other.color))
          : ('Child of $name', ConnectionGlyph.branch(other.color, me.color)),
      Kind.sibling => ('Sibling of $name', ConnectionGlyph.side(me.color, other.color)),
      Kind.friend => ('Friend of $name', ConnectionGlyph.side(me.color, other.color)),
      Kind.other => ('${c.label?.isNotEmpty == true ? _cap(c.label!) : 'Connected to'}${c.label?.isNotEmpty == true ? ' of' : ''} $name', ConnectionGlyph.side(me.color, other.color)),
    };
    final right = c.until != null
        ? '${c.since?.year ?? '?'}–${c.until!.year}'
        : c.since != null
            ? 'Since ${c.since!.year}'
            : (c.kind == Kind.parent && !iAmA ? 'Always' : '');
    return InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 52),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0xFF262833)))),
        child: Row(
          children: [
            glyph,
            const SizedBox(width: 12),
            Expanded(child: Text(text, style: Txt.sans(15))),
            Text(right, style: Txt.sans(13, color: Tone.sub)),
            const SizedBox(width: 4),
            const Icon(FluentIcons.chevron_right_16_regular, size: 16, color: Tone.faint),
          ],
        ),
      ),
    );
  }

  static String _cap(String s) => s[0].toUpperCase() + s.substring(1);
}

/// A 28 px drawing of a connection: two strands twisting (partners), a line
/// branching off another (parent and child), or two side by side.
class ConnectionGlyph extends StatelessWidget {
  const ConnectionGlyph.partner(this.a, this.b, {super.key}) : kind = Kind.partner;
  const ConnectionGlyph.branch(this.a, this.b, {super.key}) : kind = Kind.parent;
  const ConnectionGlyph.side(this.a, this.b, {super.key}) : kind = Kind.friend;

  final Color a;
  final Color b;
  final Kind kind;

  @override
  Widget build(BuildContext context) => CustomPaint(size: const Size.square(28), painter: _GlyphPainter(kind, a, b));
}

class _GlyphPainter extends CustomPainter {
  _GlyphPainter(this.kind, this.a, this.b);

  final Kind kind;
  final Color a;
  final Color b;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 28;
    Paint pen(Color c) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2 * s
      ..strokeCap = StrokeCap.round
      ..color = c;
    switch (kind) {
      case Kind.partner:
        canvas.drawPath(Path()
          ..moveTo(9 * s, 3 * s)
          ..cubicTo(9 * s, 10 * s, 19 * s, 10 * s, 19 * s, 14 * s)
          ..cubicTo(19 * s, 18 * s, 9 * s, 18 * s, 9 * s, 25 * s), pen(a));
        canvas.drawPath(Path()
          ..moveTo(19 * s, 3 * s)
          ..cubicTo(19 * s, 10 * s, 9 * s, 10 * s, 9 * s, 14 * s)
          ..cubicTo(9 * s, 18 * s, 19 * s, 18 * s, 19 * s, 25 * s), pen(b));
      case Kind.parent:
        canvas.drawLine(Offset(9 * s, 3 * s), Offset(9 * s, 25 * s), pen(a));
        canvas.drawPath(Path()
          ..moveTo(9 * s, 10 * s)
          ..cubicTo(9 * s, 16 * s, 19 * s, 15 * s, 19 * s, 21 * s)
          ..lineTo(19 * s, 25 * s), pen(b));
      default:
        canvas.drawLine(Offset(9 * s, 3 * s), Offset(9 * s, 25 * s), pen(a));
        canvas.drawLine(Offset(19 * s, 3 * s), Offset(19 * s, 25 * s), pen(b));
    }
  }

  @override
  bool shouldRepaint(_GlyphPainter old) => old.kind != kind || old.a != a || old.b != b;
}

class _DashedCircle extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = Tone.amber;
    final r = Rect.fromCircle(center: size.center(Offset.zero), radius: size.width / 2 - 1);
    for (var i = 0; i < 12; i++) {
      canvas.drawArc(r, i * 0.5236, 0.3, false, p);
    }
  }

  @override
  bool shouldRepaint(_DashedCircle old) => false;
}
