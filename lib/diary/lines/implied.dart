import '../model.dart';
import '../store.dart';

/// Stands in for someone typed as a new name, who has no id until "Add".
const newPersonId = '+new';

/// A connection that follows from one you're adding: a sibling is a child
/// of your parents too, a child of Mom is usually Dad's child too.
class Implied {
  const Implied({required this.a, required this.b, required this.kind, required this.subject, this.since, required this.on, this.why});

  final String a;
  final String b;

  /// [Kind.parent] ([a] is the parent of [b]) or [Kind.sibling].
  final Kind kind;

  /// Who the sentence is about: "Dad is Aisha’s parent too" is about Dad,
  /// "Aisha is Dad’s child too" about Aisha.
  final String subject;
  final FuzzyDate? since;

  /// Whether it's ticked to start with.
  final bool on;

  /// Why it isn't, when that's worth saying.
  final String? why;

  String get key => '${kind.name}:$a:$b';

  Connection toConnection({String? id}) => Connection(id: id ?? 'implied:$key', a: a, b: b, kind: kind, since: since);
}

/// What else adding [main] most likely means, from the lines you already
/// have. Only parent and sibling links are offered: a partnership needs its
/// own date, so it's never guessed.
///
/// - A parent's partner is the child's other parent; the child's siblings
///   are the parent's children too (unticked for a third parent).
/// - Siblings share each other's parents, and a sibling of one is a
///   sibling of the other.
/// - A new partner is the other parent of children who have only one,
///   unless they were born before the two were together.
///
/// Nobody is offered a third parent ticked, links that already exist
/// aren't offered again, and no one becomes their own ancestor.
List<Implied> implied(DiaryStore store, Connection main) {
  final out = <Implied>[];
  final projected = <String, int>{};
  int parents(String id) => projected[id] ??= store.parentsOf(id).length;
  bool linked(String x, String y) =>
      (main.involves(x) && main.involves(y)) ||
      store.connections.any((c) => c.involves(x) && c.involves(y)) ||
      out.any((i) => (i.a == x && i.b == y) || (i.a == y && i.b == x));
  bool ancestor(String x, String of) {
    final seen = <String>{};
    final todo = [...store.parentsOf(of)];
    if (main.kind == Kind.parent && main.b == of) todo.add(main.a);
    while (todo.isNotEmpty) {
      final p = todo.removeLast();
      if (p == x) return true;
      if (seen.add(p)) todo.addAll(store.parentsOf(p));
    }
    return false;
  }

  FuzzyDate? born(String id) => store.person(id)?.since;

  void add(String a, String b, Kind kind, {required String subject, FuzzyDate? since, bool on = true, String? why}) {
    if (a == b || linked(a, b)) return;
    if (kind == Kind.parent && (ancestor(b, a) || store.parentsOf(b).length >= 2)) return;
    final tick = on && (kind != Kind.parent || parents(b) < 2);
    if (kind == Kind.parent && tick) projected[b] = parents(b) + 1;
    out.add(Implied(a: a, b: b, kind: kind, subject: subject, since: since, on: tick, why: tick ? null : why));
  }

  /// Whether a partnership was there when a child was born, as far as the
  /// dates say: (it was, or can't tell; else why not).
  (bool, String?) during(FuzzyDate? since, FuzzyDate? until, FuzzyDate? birth) {
    if (birth == null) return (true, null);
    if (since != null && birth.t < since.t - 1) return (false, 'Born before they were together');
    if (until != null && birth.t > until.t + 1) return (false, 'Born after they parted');
    return (true, null);
  }

  switch (main.kind) {
    case Kind.parent:
      final p = main.a, c = main.b;
      projected[c] = parents(c) + 1;
      final childBorn = main.since ?? born(c);
      // The parent's partners, the likeliest first.
      final partners = [
        for (final x in store.connections)
          if (x.kind == Kind.partner && x.involves(p)) (x.other(p), during(x.since, x.until, childBorn)),
      ]..sort((x, y) => (x.$2.$1 ? 0 : 1).compareTo(y.$2.$1 ? 0 : 1));
      if (store.parentsOf(c).isEmpty) {
        for (final (q, (on, why)) in partners) {
          add(q, c, Kind.parent, subject: q, since: childBorn, on: on, why: why);
        }
      }
      // A third parent (a step-parent, say) isn't assumed to be the
      // siblings' parent too.
      final extra = store.parentsOf(c).length >= 2;
      for (final s in store.siblingsOf(c)) {
        add(p, s, Kind.parent, subject: s, since: born(s), on: !extra);
      }
    case Kind.sibling:
      final x = main.a, y = main.b;
      for (final (from, to) in [(x, y), (y, x)]) {
        for (final p in store.parentsOf(from)) {
          add(p, to, Kind.parent, subject: to, since: born(to) ?? (to == main.b ? main.since : null));
        }
      }
      // Siblings only by a sibling link, with no parents to carry it.
      for (final (from, to) in [(x, y), (y, x)]) {
        final mine = store.parentsOf(from).toSet();
        for (final s in store.siblingsOf(from)) {
          if (s == to || store.siblingsOf(to).contains(s)) continue;
          if (store.parentsOf(s).any(mine.contains)) continue;
          final bs = born(s), bt = born(to) ?? main.since;
          add(s, to, Kind.sibling, subject: s, since: bs == null ? bt : (bt == null || bs.t > bt.t ? bs : bt));
        }
      }
    case Kind.partner:
      final x = main.a, y = main.b;
      for (final (from, to) in [(x, y), (y, x)]) {
        for (final c in store.childrenOf(from)) {
          if (store.parentsOf(c).length != 1) continue;
          final (on, why) = during(main.since, main.until, born(c));
          add(to, c, Kind.parent, subject: to, since: born(c), on: on, why: why);
        }
      }
    case Kind.friend || Kind.other:
      break;
  }
  return out;
}

/// The parents two people will share once [adding] is saved.
Set<String> sharedParents(DiaryStore store, String x, String y, Iterable<Connection> adding) {
  Set<String> of(String id) => {...store.parentsOf(id), for (final c in adding) if (c.kind == Kind.parent && c.b == id) c.a};
  return of(x).intersection(of(y));
}
