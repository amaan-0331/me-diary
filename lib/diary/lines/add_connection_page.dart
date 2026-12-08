import 'dart:math' as math;

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../model.dart';
import '../sheets.dart';
import '../store.dart';
import '../theme.dart';
import '../when_sheet.dart';
import '../widgets.dart';
import 'edit_person_page.dart';
import 'layout.dart';
import 'lines_page.dart';

/// What [AddConnectionPage.person] is to the other person.
enum _Rel { partner, parent, child, sibling, friend, other }

/// Adding a connection, one question at a time: who, what they are to each
/// other, and since when. The preview shows the new rope or branch before
/// you commit to it.
class AddConnectionPage extends StatefulWidget {
  const AddConnectionPage({super.key, required this.person});

  final String person;

  static Route<void> route(String person) => diaryRoute((_) => AddConnectionPage(person: person), sheet: true);

  @override
  State<AddConnectionPage> createState() => _AddConnectionPageState();
}

class _AddConnectionPageState extends State<AddConnectionPage> {
  int _step = 1;
  String? _who;

  /// A new name typed in step 1: the person is only made on "Add".
  String? _newName;
  _Rel? _rel;
  final _q = TextEditingController();
  final _label = TextEditingController();
  FuzzyDate? _since, _until;
  bool _sinceSet = false, _untilSet = false;

  @override
  void dispose() {
    _q.dispose();
    _label.dispose();
    super.dispose();
  }

  String _subj(Person p) => p.isYou ? 'You' : (p.name.isEmpty ? 'They' : p.name);
  String _poss(Person? p, {bool start = false}) =>
      p == null ? (_newName == null ? 'their' : '$_newName’s') : p.isYou ? (start ? 'Your' : 'your') : '${p.name.isEmpty ? 'their' : p.name}’s';
  String _name(Person? p) => p == null ? (_newName ?? 'them') : p.isYou ? 'you' : p.name;

  Connection? _pending(DiaryStore store) {
    final who = _who, rel = _rel;
    if (who == null || rel == null) return null;
    final me = widget.person;
    final (a, b, kind) = switch (rel) {
      _Rel.partner => (me, who, Kind.partner),
      _Rel.parent => (me, who, Kind.parent),
      _Rel.child => (who, me, Kind.parent),
      _Rel.sibling => (me, who, Kind.sibling),
      _Rel.friend => (me, who, Kind.friend),
      _Rel.other => (me, who, Kind.other),
    };
    final (since, until) = _dates(store);
    return Connection(id: 'pending', a: a, b: b, kind: kind, label: rel == _Rel.other ? _label.text.trim() : null, since: since.$1, until: until.$1);
  }

  /// Since and until, filled in from the lines you already have unless
  /// you've set them: (date, why).
  ((FuzzyDate?, String), (FuzzyDate?, String)) _dates(DiaryStore store) {
    final me = store.person(widget.person)!;
    final who = _who == null ? null : store.person(_who!);
    (FuzzyDate?, String) since;
    if (_sinceSet) {
      since = (_since, '');
    } else if (_rel == _Rel.child) {
      since = (me.since, me.since == null ? '' : 'when ${_name(me)} ${me.isYou ? 'were' : 'was'} born');
    } else if (_rel == _Rel.parent) {
      since = (who?.since, who?.since == null ? '' : 'when ${_name(who)} ${who!.isYou ? 'were' : 'was'} born');
    } else {
      final a = me.since, b = who?.since;
      final later = a == null ? (b == null ? null : who) : (b == null || a.t >= b.t ? me : who);
      since = (later?.since, later == null ? '' : 'when ${_name(later)} arrived');
    }
    (FuzzyDate?, String) until;
    if (_untilSet) {
      until = (_until, '');
    } else {
      final ends = [for (final p in [me, ?who]) if (p.leftAt != null) p]..sort((x, y) => x.leftAt!.t.compareTo(y.leftAt!.t));
      until = ends.isEmpty ? (null, '') : (ends.first.leftAt, 'when ${_poss(ends.first)} line ends');
    }
    return (since, until);
  }

  void _commit() {
    final store = DiaryScope.read(context);
    if (_newName != null) {
      final group = switch (_rel) {
        _Rel.friend => PersonGroup.friend,
        _Rel.other => PersonGroup.other,
        _ => PersonGroup.family,
      };
      _who = store.addPerson(_newName!, group: group).id;
    }
    final c = _pending(store)!;
    store.connect(c.a, c.b, c.kind, label: c.label, since: c.since, until: c.until);
    Navigator.pop(context);
  }

  Future<void> _pickSince() async {
    final store = DiaryScope.read(context);
    final (since, _) = _dates(store);
    final pick = await pickWhen(context, initial: since.$1, title: 'Since when?', secondary: 'Not sure', secondaryValue: null, done: 'Set');
    if (pick == null) return;
    setState(() {
      _since = pick.date;
      _sinceSet = true;
    });
  }

  Future<void> _pickUntil() async {
    final store = DiaryScope.read(context);
    final (_, until) = _dates(store);
    final pick = await pickWhen(
      context,
      initial: until.$1 ?? FuzzyDate.year(DateTime.now().year),
      title: 'Until when?',
      secondary: 'Still connected',
      secondaryValue: null,
      done: 'Set',
    );
    if (pick == null) return;
    setState(() {
      _until = pick.date;
      _untilSet = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final store = DiaryScope.of(context);
    final me = store.person(widget.person);
    if (me == null) return const Scaffold();
    final who = _who == null ? null : store.person(_who!);
    final pending = _newName == null ? _pending(store) : null;
    final data = buildLines(store, extra: pending);
    final focus = {me.id, ?_who};
    // Move the preview to where the change shows.
    double? at;
    if (who != null) {
      final l = data.byId[who.id];
      final m = data.byId[me.id];
      final interesting = [
        if (pending?.since != null && pending!.kind == Kind.partner) pending.since!.t + 4,
        if (l?.end != null) l!.end! + 6,
        if (m?.end != null) m!.end! + 6,
      ];
      if (interesting.isNotEmpty) at = interesting.reduce(math.min).clamp(data.minT, data.nowT).toDouble();
    }
    final nextOff = (_step == 1 && _who == null && _newName == null) || (_step == 2 && (_rel == null || (_rel == _Rel.other && _label.text.trim().isEmpty)));
    final question = switch (_step) {
      1 => 'Who is it?',
      2 => '${me.isYou ? 'You are' : '${_subj(me)} is'} ${_poss(who)}…',
      _ => 'Since when?',
    };
    return SheetScaffold(
      previewHeight: 170,
      preview: LinesPreview(data: data, focus: focus, at: at),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 4, 12, 0),
            child: Row(
              children: [
                if (_step == 1)
                  RoundButton(icon: FluentIcons.dismiss_24_regular, label: 'Close', onTap: () => Navigator.pop(context))
                else
                  RoundButton(icon: FluentIcons.arrow_left_24_regular, label: 'Back a step', onTap: () => setState(() => _step--)),
                Expanded(
                  child: Text(
                    'New connection for ${me.isYou ? 'you' : me.name}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Txt.sans(14, color: Tone.sub, weight: FontWeight.w600),
                  ),
                ),
                Semantics(
                  label: 'Step $_step of 3',
                  child: Row(children: [
                    for (var i = 1; i <= 3; i++)
                      Container(
                        width: 8,
                        height: 8,
                        margin: const EdgeInsets.only(left: 6),
                        decoration: BoxDecoration(shape: BoxShape.circle, color: _step >= i ? Tone.amber : Tone.handle),
                      ),
                  ]),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 16),
              children: [
                Text('STEP $_step OF 3', style: Txt.caps(color: Tone.amber, size: 12)),
                const SizedBox(height: 2),
                Text(question, style: Txt.serif(26, height: 1.2)),
                const SizedBox(height: 14),
                ...switch (_step) {
                  1 => _whoStep(store, me),
                  2 => _relStep(me, who),
                  _ => _whenStep(store, me, who),
                },
              ],
            ),
          ),
          Container(
            decoration: const BoxDecoration(border: Border(top: BorderSide(color: Color(0xFF262833)))),
            padding: EdgeInsets.fromLTRB(20, 12, 20, 20 + MediaQuery.viewPaddingOf(context).bottom),
            child: Row(
              children: [
                Expanded(
                  child: _step == 1
                      ? BigButton(label: 'Cancel', primary: false, onTap: () => Navigator.pop(context))
                      : BigButton(label: 'Back', primary: false, onTap: () => setState(() => _step--)),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _step < 3
                      ? BigButton(label: 'Next', onTap: nextOff ? null : () => setState(() => _step++))
                      : BigButton(label: 'Add connection', onTap: _commit),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _whoStep(DiaryStore store, Person me) {
    final connected = {for (final c in store.connectionsOf(me.id)) c.other(me.id)};
    final q = _q.text.trim().toLowerCase();
    final cands = [
      for (final p in store.people)
        if (p.id != me.id && !connected.contains(p.id) && p.name.isNotEmpty && (q.isEmpty || p.name.toLowerCase().contains(q))) p,
    ];
    final exact = store.people.any((p) => p.name.toLowerCase() == q);
    return [
      SearchField(controller: _q, hint: 'Search, or type a new name', onChanged: (_) => setState(() {})),
      const SizedBox(height: 14),
      if (q.isNotEmpty && !exact)
        ChoiceRow(
          color: Tone.amber,
          title: 'Someone new: ${_q.text.trim()}',
          sub: 'Adds them to your lines',
          on: _newName == _q.text.trim(),
          onTap: () => setState(() {
            _newName = _q.text.trim();
            _who = null;
          }),
        ),
      Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 4),
        child: Text('NOT YET CONNECTED TO ${(me.isYou ? 'you' : me.name).toUpperCase()}', style: Txt.caps(color: Tone.faint, size: 12)),
      ),
      for (final p in cands)
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: ChoiceRow(
            color: p.color,
            title: p.isYou ? 'You' : p.name,
            sub: store.describe(p),
            on: _who == p.id,
            onTap: () => setState(() {
              _who = p.id;
              _newName = null;
            }),
          ),
        ),
      if (cands.isEmpty && q.isEmpty)
        Text('Everyone is already connected. Type a name to add someone new.', style: Txt.sans(14, color: Tone.sub, height: 1.5)),
    ];
  }

  List<Widget> _relStep(Person me, Person? who) {
    final m = _poss(me, start: true), w = _poss(who, start: true);
    final cards = <(_Rel, Kind, bool, String, String)>[
      (_Rel.partner, Kind.partner, false, 'Partner', 'Your two lines twine into one'),
      (_Rel.parent, Kind.parent, false, 'Parent', '$w line branches from ${_poss(me)}'),
      (_Rel.child, Kind.parent, true, 'Child', '$m line branches from ${_poss(who)}'),
      (_Rel.sibling, Kind.sibling, false, 'Sibling', 'Side by side, from the same parents'),
      (_Rel.friend, Kind.friend, false, 'Friend', 'Lines stay apart, linked'),
      (_Rel.other, Kind.other, false, 'Something else', 'Name the connection yourself'),
    ];
    final a = me.color, b = who?.color ?? Tone.sub;
    return [
      LayoutBuilder(
        builder: (context, box) {
          final w = (box.maxWidth - 10) / 2;
          return Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final (rel, kind, flip, label, desc) in cards)
                SizedBox(
                  width: w,
                  child: Semantics(
                    selected: _rel == rel,
                    button: true,
                    child: Material(
                      color: _rel == rel ? Tone.amberWash : Tone.page,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                        side: BorderSide(color: _rel == rel ? Tone.amber : Tone.edge, width: 1.5),
                      ),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onTap: () => setState(() {
                          _rel = rel;
                          _sinceSet = _untilSet = false;
                        }),
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 108),
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              switch (kind) {
                                Kind.partner => ConnectionGlyph.partner(a, b),
                                Kind.parent => flip ? ConnectionGlyph.branch(b, a) : ConnectionGlyph.branch(a, b),
                                _ => ConnectionGlyph.side(a, b),
                              },
                              const SizedBox(height: 6),
                              Text(label, style: Txt.sans(15, weight: FontWeight.w600)),
                              const SizedBox(height: 4),
                              Text(desc, style: Txt.sans(12, color: Tone.sub, height: 1.4)),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
      if (_rel == _Rel.other) ...[
        const SizedBox(height: 14),
        Container(
          height: 46,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(color: Tone.page, borderRadius: BorderRadius.circular(14), border: Border.all(color: Tone.edge)),
          child: Center(
            child: TextField(
              controller: _label,
              autofocus: true,
              onChanged: (_) => setState(() {}),
              style: Txt.sans(15),
              decoration: InputDecoration(isDense: true, hintText: 'Mentor, cousin, neighbour…', hintStyle: Txt.sans(15, color: Tone.faint)),
            ),
          ),
        ),
      ],
    ];
  }

  List<Widget> _whenStep(DiaryStore store, Person me, Person? who) {
    final ((since, sinceWhy), (until, untilWhy)) = _dates(store);
    final w = _name(who);
    final rel = _rel!;
    final spans = rel != _Rel.parent && rel != _Rel.child;
    final relName = switch (rel) {
      _Rel.partner => 'partner',
      _Rel.parent => 'parent',
      _Rel.child => 'child',
      _Rel.sibling => 'sibling',
      _Rel.friend => 'friend',
      _Rel.other => _label.text.trim(),
    };
    final effect = switch (rel) {
      _Rel.partner => 'Their lines will twine together',
      _Rel.parent => '${_poss(who, start: true)} line will branch from ${_poss(me)}',
      _Rel.child => '${_poss(me, start: true)} line will branch from ${_poss(who)}',
      _Rel.sibling => 'Their lines will sit side by side',
      _ => 'Shown on both their pages',
    };
    Widget field(String label, String value, String why, VoidCallback onTap, {bool muted = false}) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(label, style: Txt.sans(13, color: Tone.sub, weight: FontWeight.w600)),
            const SizedBox(height: 6),
            Material(
              color: Tone.page,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: const BorderSide(color: Tone.edge)),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: onTap,
                child: Container(
                  height: 50,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Row(
                    children: [
                      Expanded(child: Text(value, style: Txt.sans(15, color: muted ? Tone.faint : Tone.text))),
                      Text(why, style: Txt.sans(12, color: Tone.faint)),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
    return [
      field('Since', since?.label ?? 'Pick a year', sinceWhy, _pickSince, muted: since == null),
      if (spans) ...[
        const SizedBox(height: 12),
        field('Until', until?.label ?? 'Still connected', untilWhy, _pickUntil, muted: until == null),
      ],
      const SizedBox(height: 12),
      Text(
        sinceWhy.isNotEmpty || untilWhy.isNotEmpty ? 'Filled in from the lines you already have. Tap to change.' : 'A year is enough. You can change it later.',
        style: Txt.sans(12, color: Tone.faint, height: 1.45),
      ),
      const SizedBox(height: 12),
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(color: Tone.page, borderRadius: BorderRadius.circular(16), border: Border.all(color: Tone.edge)),
        child: Row(
          children: [
            Dot(me.color, size: 10),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${me.isYou ? 'You' : me.name}, $relName of $w', style: Txt.sans(15, weight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text(effect, style: Txt.sans(13, color: Tone.sub)),
                ],
              ),
            ),
          ],
        ),
      ),
    ];
  }
}
