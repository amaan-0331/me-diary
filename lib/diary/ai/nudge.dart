import '../model.dart';
import '../store.dart';

/// After a while, the talk points you to a real person: someone from your
/// lighter days lately, with the memory that makes them come to mind.
///
/// Chosen here, not by the model (in tests the models ignored being asked).
/// Never someone who has died, an ex, someone you drifted from, or a child,
/// and nothing you asked not to be brought up.
class Nudge {
  const Nudge(this.person, this.entry);

  final Person person;

  /// A light entry with them: what the card shows.
  final Entry entry;

  /// A first line for "Say hi", for you to change before sending.
  String get hello => 'Hey ${person.called}! Thinking of you. Free sometime this week?';
}

/// How light an entry felt: the feeling's heavy-to-light, when there is one.
bool isLight(Entry e) => e.feeling != null && e.feeling!.x >= .2;

/// Whether [p] may ever be suggested: still in your life, not an ex, not a
/// child.
bool mayNudgeTo(DiaryStore store, Person p, DateTime now) {
  if (p.isYou || p.left != null || store.hushedPeople.contains(p)) return false;
  final me = store.you.id;
  for (final c in store.connections) {
    // An ex: a partnership with you that ended.
    if (c.kind == Kind.partner && c.involves(me) && c.involves(p.id) && c.until != null) return false;
  }
  final born = p.group == PersonGroup.family ? p.since : null;
  if (born != null && now.year - born.year < 16) return false;
  if (store.childrenOf(me).contains(p.id) && (born == null || now.year - born.year < 16)) return false;
  return true;
}

/// Who to suggest, if anyone: the person in the most light entries over the
/// last four months (more recent counts more), leaving out anyone already
/// named in this talk.
Nudge? pickNudge(DiaryStore store, {required String talkSoFar, DateTime? now}) {
  final today = now ?? DateTime.now();
  final from = today.subtract(const Duration(days: 120));
  final said = talkSoFar.toLowerCase();
  final score = <String, double>{};
  final best = <String, Entry>{};
  for (final e in store.entries) {
    final d = e.date.date;
    if (d == null || d.isBefore(from) || d.isAfter(today) || !isLight(e) || !store.comesUp(e)) continue;
    final weight = 1 + (1 - today.difference(d).inDays / 120);
    for (final id in e.people) {
      score[id] = (score[id] ?? 0) + weight;
      final b = best[id];
      if (b == null || e.feeling!.x > b.feeling!.x + .15 || (e.feeling!.x >= b.feeling!.x - .15 && e.t > b.t)) best[id] = e;
    }
  }
  final ranked = score.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
  for (final s in ranked) {
    final p = store.person(s.key);
    if (p == null || !mayNudgeTo(store, p, today)) continue;
    if (RegExp('\\b${RegExp.escape(p.called.toLowerCase())}\\b').hasMatch(said)) continue;
    return Nudge(p, best[s.key]!);
  }
  return null;
}

/// When to offer it: once in a talk, after a few messages, and at most once
/// a day. Never in a talk that turned to crisis.
bool nudgeDue({required int yourMessages, required Duration talking, required bool crisis, required bool nudged, DateTime? lastNudge, DateTime? now}) {
  if (crisis || nudged) return false;
  final t = now ?? DateTime.now();
  if (lastNudge != null && t.difference(lastNudge) < const Duration(hours: 20)) return false;
  return yourMessages >= 6 || (yourMessages >= 4 && talking >= const Duration(minutes: 8));
}
