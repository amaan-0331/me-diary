import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:material_ui/material_ui.dart';

import 'model.dart';
import 'store.dart';
import 'suggest.dart';
import 'theme.dart';
import 'widgets.dart';

/// The suggestions for one entry while it's being written: what the words
/// say, less what's on it already or waved away. The write page and the
/// quick note each keep one, and [read] it again as the text changes.
class Suggestions {
  Suggestions({this.dateSet = false});

  /// You've set the date yourself (or it's an entry from before): the
  /// words don't move it.
  bool dateSet;

  List<String> _mentioned = const [];
  DateHint? _said;

  /// Waved away, for as long as the page is open: `p:<id>`, `d:<date>`.
  final _notNow = <String>{};

  void read(DiaryStore s, String text) {
    _mentioned = peopleIn(s, text);
    _said = dateSet ? null : dateIn(text, DateTime.now(), born: s.you.since);
  }

  List<Person> people(DiaryStore s, Entry e) => [
    for (final id in _mentioned)
      if (!e.people.contains(id) && !_notNow.contains('p:$id')) ?s.person(id),
  ];

  FuzzyDate? date(Entry e) {
    final d = _said?.date;
    if (d == null || dateSet || d == e.date || _notNow.contains('d:$d')) return null;
    return d;
  }

  /// Taken off the entry: don't offer them again straight away.
  void removed(String personId) => _notNow.add('p:$personId');

  /// The × on the row: everything it shows now.
  void notNow(DiaryStore s, Entry e) {
    for (final p in people(s, e)) {
      _notNow.add('p:${p.id}');
    }
    if (date(e) case final d?) _notNow.add('d:$d');
  }
}

/// What the words suggest, a tap each to add, above a page's buttons.
/// Nothing at all when there's nothing to suggest.
class SuggestionRow extends StatelessWidget {
  const SuggestionRow({super.key, this.date, required this.people, required this.onDate, required this.onPerson, required this.onNotNow});

  final FuzzyDate? date;
  final List<Person> people;
  final ValueChanged<FuzzyDate> onDate;
  final ValueChanged<Person> onPerson;
  final VoidCallback onNotNow;

  @override
  Widget build(BuildContext context) => AnimatedSize(
    duration: const Duration(milliseconds: 200),
    curve: Curves.easeOutCubic,
    alignment: Alignment.bottomCenter,
    child: date == null && people.isEmpty ? const SizedBox(width: double.infinity) : _row(),
  );

  Widget _row() {
    final date = this.date;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: SizedBox(
        height: 36,
        child: Row(
          children: [
            Expanded(
              // Fades at the end, so one cut off reads as more to scroll to.
              child: ShaderMask(
                shaderCallback: (r) => const LinearGradient(colors: [Colors.white, Colors.white, Colors.transparent], stops: [0, .9, 1]).createShader(r),
                blendMode: BlendMode.dstIn,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.only(left: 4, right: 24),
                  children: [
                    if (date != null)
                      _Suggestion(
                        lead: const Icon(FluentIcons.calendar_ltr_20_regular, size: 15),
                        label: relativeDay(date),
                        semantics: 'Set the date to ${relativeDay(date)}',
                        onTap: () => onDate(date),
                      ),
                    for (final p in people) _Suggestion(lead: Dot(p.color, size: 9), label: p.called, semantics: 'Add ${p.called}', onTap: () => onPerson(p)),
                  ],
                ),
              ),
            ),
            Semantics(
              button: true,
              label: 'Not now',
              child: InkResponse(
                onTap: onNotNow,
                radius: 18,
                child: const SizedBox(width: 36, height: 36, child: Icon(FluentIcons.dismiss_16_regular, size: 16, color: Tone.faint)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A suggestion: faint, with a + to say it isn't on the entry yet.
class _Suggestion extends StatelessWidget {
  const _Suggestion({required this.lead, required this.label, required this.semantics, required this.onTap});

  final Widget lead;
  final String label;
  final String semantics;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(right: 8),
    child: Semantics(
      button: true,
      label: semantics,
      excludeSemantics: true,
      child: Pill(
        filled: false,
        height: 34,
        padding: const EdgeInsets.only(left: 10, right: 14),
        onTap: onTap,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(FluentIcons.add_16_regular, size: 14, color: Tone.amber),
            const SizedBox(width: 6),
            lead,
            const SizedBox(width: 7),
            Text(label, style: Txt.sans(14, color: Tone.sub)),
          ],
        ),
      ),
    ),
  );
}
