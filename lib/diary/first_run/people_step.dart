import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../handoff.dart';
import '../lines/assistant_apps.dart';
import '../lines/edit_person_page.dart';
import '../lines/implied.dart';
import '../lines/layout.dart';
import '../lines/lines_page.dart';
import '../model.dart';
import '../sheets.dart';
import '../store.dart';
import '../theme.dart';
import '../when_sheet.dart';
import '../widgets.dart';
import 'step_page.dart';

/// A quick way to add someone on the people step.
enum Slot {
  mum('Mum', 'Mum'),
  dad('Dad', 'Dad'),
  sibling('Brother or sister', null),
  grandparent('Grandparent', null),
  partner('Partner', null),
  child('Child', null),
  friend('Friend', null);

  const Slot(this.label, this.fallback);

  final String label;

  /// The name to use when none is typed.
  final String? fallback;

  bool get family => this != Slot.friend;
}

/// Step 2: who's in your life. Tap a slot to add someone, or hand the
/// questions to an assistant ([onAssistant], with the app's package, or
/// null for the share sheet).
class PeopleStep extends StatefulWidget {
  const PeopleStep({super.key, required this.onAssistant, required this.onNext});

  final ValueChanged<String?> onAssistant;
  final VoidCallback onNext;

  @override
  State<PeopleStep> createState() => _PeopleStepState();
}

class _PeopleStepState extends State<PeopleStep> {
  List<String> _apps = const [];
  LinesData? _data;
  int _rev = -1;

  @override
  void initState() {
    super.initState();
    Handoff.installedAssistants().then((apps) {
      if (mounted) setState(() => _apps = apps);
    });
  }

  Future<void> _slot(Slot slot) async {
    final store = DiaryScope.read(context);
    final parents = [for (final id in store.parentsOf(store.you.id)) ?store.person(id)];
    final got = await showSheet<_Added>(context, _SlotSheet(slot: slot, parents: parents));
    if (got == null || !mounted) return;
    addFromSlot(store, slot, got.name, got.date, side: got.side);
  }

  @override
  Widget build(BuildContext context) {
    final store = DiaryScope.of(context);
    if (_rev != store.revision) {
      _rev = store.revision;
      _data = buildLines(store);
    }
    final you = store.you.id;
    final parents = store.parentsOf(you);
    final own = {...store.partnersOf(you), ..._descendants(store, you)};
    final people = [for (final p in store.people) if (!p.isYou && p.name.trim().isNotEmpty) p];
    final friends = [for (final p in people) if (p.group != PersonGroup.family && !own.contains(p.id)) p];
    final mine = [for (final p in people) if (own.contains(p.id)) p];
    final from = [for (final p in people) if (!own.contains(p.id) && !friends.contains(p)) p];
    Widget row(Person p) => _PersonRow(
          person: p,
          relation: store.relationToYou(p.id),
          onTap: () => Navigator.push(context, EditPersonPage.route(p.id)),
        );
    return StepPage(
      top: LinesPreview(data: _data!, height: 170),
      caps: 'STEP 2 OF 3 · YOUR PEOPLE',
      title: 'Who’s in your life?',
      sub: 'Tap to add someone, or talk it through with an assistant.',
      body: [
        _caps('WHERE YOU’RE FROM'),
        ...from.map(row),
        _SlotRow(
          slots: [
            if (parents.length < 2 && !_named(store, parents, 'Mum')) Slot.mum,
            if (parents.length < 2 && !_named(store, parents, 'Dad')) Slot.dad,
            Slot.sibling,
            Slot.grandparent,
          ],
          onTap: _slot,
        ),
        const SizedBox(height: 18),
        _caps('YOUR OWN FAMILY'),
        ...mine.map(row),
        _SlotRow(slots: [if (store.partnersOf(you).isEmpty) Slot.partner, Slot.child], onTap: _slot),
        const SizedBox(height: 18),
        _caps('FRIENDS'),
        ...friends.map(row),
        _SlotRow(slots: const [Slot.friend], onTap: _slot),
        const SizedBox(height: 24),
        _AssistantCard(apps: _apps, onTap: widget.onAssistant),
      ],
      bottom: [BigButton(label: people.isEmpty ? 'Skip for now' : 'Next', primary: people.isNotEmpty, onTap: widget.onNext)],
    );
  }

  static bool _named(DiaryStore store, List<String> ids, String name) =>
      ids.any((id) => store.person(id)?.called.toLowerCase() == name.toLowerCase());

  static Set<String> _descendants(DiaryStore store, String id) {
    final out = <String>{};
    final todo = [...store.childrenOf(id)];
    while (todo.isNotEmpty) {
      final c = todo.removeLast();
      if (out.add(c)) todo.addAll(store.childrenOf(c));
    }
    return out;
  }

  Widget _caps(String s) => Padding(padding: const EdgeInsets.only(bottom: 6), child: Text(s, style: Txt.caps(color: Tone.faint, size: 11)));
}

/// Adds someone from a [slot] in [store], placed around you: a parent is
/// the parent of your brothers and sisters too, a child is your partner's
/// child too (as when adding a connection), a grandparent is the parent of
/// [side] (or of your only parent). Returns them.
Person addFromSlot(DiaryStore store, Slot slot, String name, FuzzyDate? date, {String? side}) {
  final you = store.you.id;
  final typed = name.trim();
  final p = store.addPerson(
    typed.isEmpty ? (slot.fallback ?? slot.label) : typed,
    group: slot.family ? PersonGroup.family : PersonGroup.friend,
    // A partner's date is when you got together, not their birth.
    since: slot == Slot.partner ? null : date,
  );
  if (typed.isNotEmpty && slot.fallback != null && typed.toLowerCase() != slot.fallback!.toLowerCase()) {
    // "Farah", called Mum.
    p.setNickname(slot.fallback);
    store.putPerson(p);
  }
  void withImplied(Connection main) {
    for (final i in implied(store, main)) {
      if (i.on) store.connect(i.a, i.b, i.kind, since: i.since);
    }
    store.connect(main.a, main.b, main.kind, since: main.since);
  }

  switch (slot) {
    case Slot.mum || Slot.dad:
      withImplied(Connection(id: 'new', a: p.id, b: you, kind: Kind.parent));
    case Slot.sibling:
      final parents = store.parentsOf(you);
      if (parents.isEmpty) {
        store.connect(you, p.id, Kind.sibling);
      } else {
        for (final parent in parents) {
          store.connect(parent, p.id, Kind.parent);
        }
      }
    case Slot.grandparent:
      final parents = store.parentsOf(you);
      final of = side ?? (parents.length == 1 ? parents.first : null);
      if (of != null) {
        store.connect(p.id, of, Kind.parent);
      } else {
        store.connect(you, p.id, Kind.other, label: 'Grandparent');
      }
    case Slot.partner:
      store.connect(you, p.id, Kind.partner, since: date);
    case Slot.child:
      withImplied(Connection(id: 'new', a: you, b: p.id, kind: Kind.parent));
    case Slot.friend:
      store.connect(you, p.id, Kind.friend, since: date);
  }
  return p;
}

class _Added {
  const _Added(this.name, this.date, this.side);

  final String name;
  final FuzzyDate? date;
  final String? side;
}

class _SlotSheet extends StatefulWidget {
  const _SlotSheet({required this.slot, required this.parents});

  final Slot slot;
  final List<Person> parents;

  @override
  State<_SlotSheet> createState() => _SlotSheetState();
}

class _SlotSheetState extends State<_SlotSheet> {
  final _name = TextEditingController();
  FuzzyDate? _date;
  String? _side;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Slot get slot => widget.slot;

  String get _dateTitle => switch (slot) {
        Slot.partner => 'Together since',
        Slot.friend => 'When did you meet?',
        _ => 'When were they born?',
      };

  Future<void> _pickDate() async {
    final pick = await pickWhen(
      context,
      initial: _date ?? FuzzyDate.year(DateTime.now().year - (slot == Slot.child ? 5 : slot == Slot.friend || slot == Slot.partner ? 8 : 55)),
      title: _dateTitle,
      subtitle: 'A year is enough. Close is fine.',
      secondary: 'Not sure',
      secondaryValue: null,
      done: 'Set',
    );
    if (pick == null || !mounted) return;
    setState(() => _date = pick.date);
  }

  bool get _ok => _name.text.trim().isNotEmpty || slot.fallback != null;

  void _done() {
    if (!_ok) return;
    Navigator.pop(context, _Added(_name.text, _date, _side));
  }

  @override
  Widget build(BuildContext context) {
    final sides = slot == Slot.grandparent && widget.parents.length > 1;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SheetHandle(),
        sheetTitle(
          switch (slot) {
            Slot.mum => 'Your mum',
            Slot.dad => 'Your dad',
            Slot.sibling => 'A brother or sister',
            Slot.grandparent => 'A grandparent',
            Slot.partner => 'Your partner',
            Slot.child => 'Your child',
            Slot.friend => 'A friend',
          },
          slot.fallback != null ? 'Their name, or just ${slot.fallback}.' : null,
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            decoration: BoxDecoration(color: Tone.page, borderRadius: BorderRadius.circular(14), border: Border.all(color: Tone.edge)),
            child: TextField(
              controller: _name,
              autofocus: true,
              textCapitalization: TextCapitalization.words,
              style: Txt.sans(16),
              decoration: InputDecoration(border: InputBorder.none, hintText: slot.fallback ?? 'Their name', hintStyle: Txt.sans(16, color: Tone.faint)),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _done(),
            ),
          ),
        ),
        if (sides)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final p in widget.parents)
                  Pill(
                    onTap: () => setState(() => _side = p.id),
                    height: 36,
                    selected: _side == p.id,
                    child: Text('${p.called}’s side', style: Txt.sans(14, weight: FontWeight.w500)),
                  ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
          child: Row(
            children: [
              Text(_dateTitle, style: Txt.sans(14, color: Tone.sub)),
              const Spacer(),
              Pill(
                onTap: _pickDate,
                height: 36,
                child: Text(_date?.label ?? 'Not sure', style: Txt.sans(14, weight: FontWeight.w500, color: _date == null ? Tone.sub : Tone.text)),
              ),
            ],
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(20, 20, 20, 16 + MediaQuery.viewPaddingOf(context).bottom),
          child: BigButton(label: 'Add', onTap: _ok && (!sides || _side != null) ? _done : null),
        ),
      ],
    );
  }
}

class _SlotRow extends StatelessWidget {
  const _SlotRow({required this.slots, required this.onTap});

  final List<Slot> slots;
  final ValueChanged<Slot> onTap;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final s in slots)
              Pill(
                onTap: () => onTap(s),
                height: 36,
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(FluentIcons.add_16_regular, color: Tone.amber),
                  const SizedBox(width: 6),
                  Text(s.label, style: Txt.sans(14, weight: FontWeight.w500)),
                ]),
              ),
          ],
        ),
      );
}

class _PersonRow extends StatelessWidget {
  const _PersonRow({required this.person, required this.relation, required this.onTap});

  final Person person;
  final String? relation;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 9),
          child: Row(
            children: [
              Dot(person.color, size: 10, glow: true),
              const SizedBox(width: 12),
              Expanded(
                child: Text.rich(
                  TextSpan(children: [
                    TextSpan(text: person.name, style: Txt.sans(15, weight: FontWeight.w500)),
                    if (relation != null) TextSpan(text: '  ·  ${relation!.replaceFirst('Your ', '').capitalized}', style: Txt.sans(13, color: Tone.faint)),
                  ]),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const Icon(FluentIcons.chevron_right_16_regular, size: 16, color: Tone.faint),
            ],
          ),
        ),
      );
}

extension on String {
  String get capitalized => isEmpty ? this : this[0].toUpperCase() + substring(1);
}

class _AssistantCard extends StatelessWidget {
  const _AssistantCard({required this.apps, required this.onTap});

  final List<String> apps;
  final ValueChanged<String?> onTap;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: Tone.amberWash, borderRadius: BorderRadius.circular(20), border: Border.all(color: Tone.warmEdge)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              const Icon(FluentIcons.sparkle_24_regular, color: Tone.amber, size: 22),
              const SizedBox(width: 10),
              Expanded(child: Text('Talk it through with an assistant', style: Txt.sans(16, weight: FontWeight.w600))),
            ]),
            const SizedBox(height: 6),
            Text(
              'It asks about your family and friends. You check the list, then Me adds everyone.',
              style: Txt.sans(13.5, color: Tone.soft, height: 1.45),
            ),
            const SizedBox(height: 14),
            AssistantApps(apps: apps, onTap: onTap),
          ],
        ),
      );
}
