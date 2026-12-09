import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../model.dart';
import '../sheets.dart';
import '../store.dart';
import '../theme.dart';
import '../widgets.dart';
import 'assistant.dart';
import 'family_file.dart';

/// Checking a list of people before they're added: an assistant's reply,
/// or the people someone in the family sent (who first asks which of them
/// you are). Untick anyone it got wrong, then add the rest.
class CheckPeople extends StatefulWidget {
  const CheckPeople({super.key, required this.text, required this.source, required this.onAdded, required this.onWrong, this.wrongLabel = 'That’s not the right text'});

  /// What was copied or shared.
  final String text;

  /// Where it came from, said in a sentence: "Found on your clipboard".
  final String source;

  /// After adding: how many people were added.
  final ValueChanged<int> onAdded;

  /// It wasn't the list, or you'd rather not.
  final VoidCallback onWrong;
  final String wrongLabel;

  @override
  State<CheckPeople> createState() => _CheckPeopleState();
}

class _CheckPeopleState extends State<CheckPeople> {
  FamilyFile? _family;
  String? _me;
  bool _meChosen = false;

  AssistantReply? _reply;
  String? _error;
  final _off = <String>{};

  /// From a preview of the whole reply: each person's colour and what
  /// they'd be to you.
  final _color = <String, Color>{};
  final _relation = <String, String>{};

  @override
  void initState() {
    super.initState();
    _family = FamilyFile.read(widget.text);
    if (_family == null) _read(null);
  }

  void _read(String? me) {
    final store = DiaryScope.read(context);
    try {
      final reply = me == null ? readReply(store, widget.text) : _family!.replyFor(store, me);
      _reply = reply;
      final draft = DiaryStore.draft(store), ids = <String, String>{};
      reply.applyTo(draft, ids: ids);
      for (final p in reply.people) {
        final id = ids[p.key];
        final person = id == null ? null : draft.person(id);
        if (person == null) continue;
        _color[p.key] = person.color;
        if (draft.relationToYou(id!) case final r?) _relation[p.key] = r;
      }
    } on FormatException catch (e) {
      _error = e.message;
    }
  }

  void _add() {
    final reply = _reply!.without(_off);
    reply.applyTo(DiaryScope.read(context));
    widget.onAdded(reply.added.length);
  }

  @override
  Widget build(BuildContext context) {
    if (_family != null && !_meChosen) return _whoAreYou(_family!);
    final reply = _reply;
    if (reply == null || reply.isEmpty) return _nothing(reply);
    final on = reply.without(_off);
    final n = on.added.length;
    final groups = [
      for (final g in [PersonGroup.family, PersonGroup.friend, PersonGroup.other])
        (g, [for (final p in reply.people) if (p.isNew && p.group == g) p]),
    ];
    final changed = reply.changed;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
            children: [
              _Banner(text: widget.source, count: reply.added.length, links: reply.links.length, from: _family?.from),
              const SizedBox(height: 18),
              Text('Check before adding', style: Txt.serif(28, height: 1.2)),
              const SizedBox(height: 6),
              Text('Untick anyone it got wrong. You can fix details later.', style: Txt.sans(14, color: Tone.sub, height: 1.5)),
              if (reply.youChanges.isNotEmpty) ...[
                const SizedBox(height: 16),
                _caps('YOU'),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                  child: Row(children: [
                    const Dot(youColor, size: 10),
                    const SizedBox(width: 12),
                    Expanded(child: Text(reply.youChanges.join(' · '), style: Txt.sans(15))),
                  ]),
                ),
              ],
              for (final (g, list) in groups)
                if (list.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  _caps('${g.title.toUpperCase()} · ${list.length}'),
                  for (final p in list) _row(p),
                ],
              if (changed.isNotEmpty) ...[
                const SizedBox(height: 14),
                _caps('ALREADY HERE · CHANGES'),
                for (final p in changed) _row(p, sub: p.changes.join(', ')),
              ],
              if (reply.leftOut.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text(
                  reply.leftOut.length == 1 ? 'One thing couldn’t be used: ${reply.leftOut.first}' : '${reply.leftOut.length} things couldn’t be used, like: ${reply.leftOut.first}',
                  style: Txt.sans(12, color: Tone.faint, height: 1.5),
                ),
              ],
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              BigButton(
                label: n > 0 ? (n == 1 ? 'Add 1 person' : 'Add $n people') : 'Add them',
                onTap: on.isEmpty ? null : _add,
              ),
              TextButton(onPressed: widget.onWrong, child: Text(widget.wrongLabel, style: Txt.sans(14, color: Tone.sub))),
            ],
          ),
        ),
      ],
    );
  }

  Widget _caps(String s) => Padding(padding: const EdgeInsets.only(bottom: 2), child: Text(s, style: Txt.caps(color: Tone.faint, size: 11)));

  Widget _row(ReplyPerson p, {String? sub}) => CheckRow(
        color: _color[p.key] ?? Tone.sub,
        title: p.name,
        aka: p.nickname,
        sub: sub ?? [?_relation[p.key], ?_date(p)].join(' · '),
        on: !_off.contains(p.key),
        onTap: () => setState(() => _off.contains(p.key) ? _off.remove(p.key) : _off.add(p.key)),
      );

  static String? _date(ReplyPerson p) {
    final since = p.since, end = p.leftAt;
    if (since == null) return p.left == Left.passed ? 'passed away' : null;
    final word = p.group == PersonGroup.family ? 'Born' : 'Met';
    // "Met around 2015", "Born early 1990", "Met March 2010".
    final when = since.label.replaceFirstMapped(RegExp('^(Around|Early|Mid|Late) '), (m) => '${m[1]!.toLowerCase()} ');
    if (p.left == Left.passed) return end == null ? '$word $when, passed away' : '${since.year}–${end.year}';
    return '$word $when';
  }

  Widget _nothing(AssistantReply? reply) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(reply == null ? 'That isn’t the list' : 'Nothing new in it', style: Txt.serif(28, height: 1.2)),
            const SizedBox(height: 10),
            Text(
              _error ?? (reply!.already > 0 ? 'Everyone in it is already in your people.' : 'There’s no one in it Me can add.'),
              style: Txt.sans(15, color: Tone.sub, height: 1.5),
            ),
            const Spacer(),
            BigButton(label: 'Try again', onTap: widget.onWrong),
          ],
        ),
      );

  Widget _whoAreYou(FamilyFile f) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
              children: [
                _Banner(text: widget.source, count: f.people.length, links: 0, from: f.from),
                const SizedBox(height: 18),
                Text('Which one is you?', style: Txt.serif(28, height: 1.2)),
                const SizedBox(height: 6),
                Text(
                  'Everyone else is placed around you. Only names, dates and who’s who came across: never ${f.from}’s entries.',
                  style: Txt.sans(14, color: Tone.sub, height: 1.5),
                ),
                const SizedBox(height: 12),
                for (final p in f.people)
                  CheckRow(
                    color: p.id == _me ? youColor : Tone.handle,
                    title: p.name,
                    aka: p.nickname,
                    sub: [if (p.id == f.people.first.id) 'Sent it', if (p.born != null) 'Born ${p.born}'].join(' · '),
                    on: p.id == _me,
                    onTap: () => setState(() => _me = p.id),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                BigButton(
                  label: 'That’s me',
                  onTap: _me == null
                      ? null
                      : () => setState(() {
                            _meChosen = true;
                            _read(_me);
                          }),
                ),
                TextButton(onPressed: widget.onWrong, child: Text('I’m not in it', style: Txt.sans(14, color: Tone.sub))),
              ],
            ),
          ),
        ],
      );
}

class _Banner extends StatelessWidget {
  const _Banner({required this.text, required this.count, required this.links, this.from});

  final String text;
  final int count;
  final int links;
  final String? from;

  @override
  Widget build(BuildContext context) {
    final what = from != null
        ? '$from’s people: ${count == 1 ? '1 person' : '$count people'}'
        : '${count == 1 ? '1 person' : '$count people'}, ${links == 1 ? '1 connection' : '$links connections'}';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(color: Tone.amberWash, borderRadius: BorderRadius.circular(16), border: Border.all(color: Tone.warmEdge)),
      child: Row(
        children: [
          const Icon(FluentIcons.clipboard_text_ltr_20_regular, size: 20, color: Tone.amber),
          const SizedBox(width: 12),
          Expanded(
            child: Text.rich(
              TextSpan(children: [
                TextSpan(text: '$text: '),
                TextSpan(text: what, style: Txt.sans(13, color: Tone.amber, weight: FontWeight.w600)),
              ]),
              style: Txt.sans(13, color: Tone.soft, height: 1.45),
            ),
          ),
        ],
      ),
    );
  }
}

/// [CheckPeople] on its own page: for a list shared to Me, or pasted on
/// People, outside the first run.
class CheckPeoplePage extends StatelessWidget {
  const CheckPeoplePage({super.key, required this.text, required this.source});

  final String text;
  final String source;

  static Route<void> route(String text, String source) =>
      diaryRoute((_) => CheckPeoplePage(text: text, source: source), name: '/diary/people/check', sheet: true);

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
                  child: RoundButton(icon: FluentIcons.dismiss_24_regular, label: 'Close', onTap: () => Navigator.pop(context)),
                ),
              ),
              Expanded(
                child: CheckPeople(
                  text: text,
                  source: source,
                  wrongLabel: 'Not now',
                  onWrong: () => Navigator.pop(context),
                  onAdded: (n) {
                    final messenger = ScaffoldMessenger.maybeOf(context);
                    Navigator.pop(context);
                    messenger?.showSnackBar(SnackBar(content: Text(n == 1 ? 'Added 1 person' : n > 1 ? 'Added $n people' : 'Added')));
                  },
                ),
              ),
            ],
          ),
        ),
      );
}
