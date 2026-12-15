import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'ai/feelings.dart';
import 'feeling.dart';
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
  List<String> _felt = const [];
  String? _feltFor;
  int _feeling = 0;

  /// Waved away, for as long as the page is open: `p:<id>`, `d:<date>`,
  /// `f:<word>`.
  final _notNow = <String>{};

  void read(DiaryStore s, String text) {
    _mentioned = peopleIn(s, text);
    _said = dateSet ? null : dateIn(text, DateTime.now(), born: s.you.since);
    // Writing has started: get the feelings model ready meanwhile.
    if (text.trim().isNotEmpty) Feelings.warm();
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

  /// How [text] reads, when the feelings model is on this phone: true when
  /// that changes what to offer. Slower than [read], so called less often;
  /// an older call finishing late is dropped. Not run when it can't change
  /// anything: the same text again, too few words, or no room on [e] for
  /// another word.
  Future<bool> feel(String text, Entry e) async {
    final n = ++_feeling;
    if (text == _feltFor || (e.feeling?.words.length ?? 0) >= Feeling.maxWords) return false;
    if (!Feelings.enough(text)) {
      _feltFor = text;
      if (_felt.isEmpty) return false;
      _felt = const [];
      return true;
    }
    final model = await Feelings.get();
    if (model == null) return false;
    List<String> words;
    try {
      words = await model.suggest(text);
    } catch (e) {
      debugPrint('Feelings: $e');
      return false;
    }
    if (n != _feeling) return false;
    _feltFor = text;
    if (listEquals(words, _felt)) return false;
    _felt = words;
    return true;
  }

  /// Feeling words to offer, while there's room for another.
  List<String> feelings(Entry e) {
    final has = e.feeling?.words ?? const [];
    if (has.length >= Feeling.maxWords) return const [];
    return [
      for (final w in _felt)
        if (!has.contains(w) && !_notNow.contains('f:$w')) w,
    ];
  }

  /// [f] with [word] added: just that word when there's no feeling yet,
  /// otherwise one more word on the spot you picked.
  static Feeling withWord(Feeling? f, String word) =>
      f == null ? Feeling.word(word) : Feeling(f.x, f.y, [...f.words.where((w) => w != word), word].take(Feeling.maxWords).toList());

  /// Taken off the entry: don't offer them again straight away.
  void removed(String personId) => _notNow.add('p:$personId');

  /// The feeling changed by hand: words taken off it aren't offered again.
  void feelingChanged(Feeling? was, Feeling? now) {
    for (final w in was?.words ?? const <String>[]) {
      if (!(now?.words.contains(w) ?? false)) _notNow.add('f:$w');
    }
  }

  /// The × on the row: everything it shows now.
  void notNow(DiaryStore s, Entry e) {
    for (final p in people(s, e)) {
      _notNow.add('p:${p.id}');
    }
    if (date(e) case final d?) _notNow.add('d:$d');
    for (final w in feelings(e)) {
      _notNow.add('f:$w');
    }
  }
}

/// What the words suggest, a tap each to add, above a page's buttons.
/// Nothing at all when there's nothing to suggest.
class SuggestionRow extends StatelessWidget {
  const SuggestionRow({
    super.key,
    this.date,
    required this.people,
    this.feelings = const [],
    required this.onDate,
    required this.onPerson,
    this.onFeeling,
    required this.onNotNow,
  });

  final FuzzyDate? date;
  final List<Person> people;

  /// Feeling words, from the feelings model (ai/feelings.dart).
  final List<String> feelings;
  final ValueChanged<FuzzyDate> onDate;
  final ValueChanged<Person> onPerson;
  final ValueChanged<String>? onFeeling;
  final VoidCallback onNotNow;

  @override
  Widget build(BuildContext context) => AnimatedSize(
    duration: const Duration(milliseconds: 200),
    curve: Curves.easeOutCubic,
    alignment: Alignment.bottomCenter,
    child: date == null && people.isEmpty && feelings.isEmpty ? const SizedBox(width: double.infinity) : _row(),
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
                      SuggestionChip(
                        lead: const Icon(FluentIcons.calendar_ltr_20_regular, size: 15),
                        label: relativeDay(date),
                        semantics: 'Set the date to ${relativeDay(date)}',
                        onTap: () => onDate(date),
                      ),
                    for (final p in people) SuggestionChip(lead: Dot(p.color, size: 9), label: p.called, semantics: 'Add ${p.called}', onTap: () => onPerson(p)),
                    for (final w in feelings)
                      if (feelingWords[w] case (final x, final y))
                        SuggestionChip(lead: FeelingBadge(x, y, size: 14), label: w, semantics: 'Felt $w', onTap: () => onFeeling?.call(w)),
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

/// A suggestion: faint, with a + to say it isn't on the entry yet. Also
/// shown as an example where AI is turned on (ai/ai_setup.dart).
class SuggestionChip extends StatelessWidget {
  const SuggestionChip({super.key, required this.lead, required this.label, required this.semantics, required this.onTap});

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
