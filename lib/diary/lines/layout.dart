import 'dart:math' as math;
import 'dart:ui' show Color;

import '../model.dart';
import '../store.dart';

/// One person's line, placed: which column (slot) it runs in, when it
/// starts and ends, who it twines with and which line it branches from.
class LinePerson {
  LinePerson({
    required this.id,
    required this.name,
    required this.color,
    required this.start,
    this.end,
    required this.slot,
    this.side = 0,
    this.partner,
    this.union = 0,
    this.unionEnd,
    this.from,
  });

  final String id;
  String name;
  Color color;
  final double start;
  final double? end;
  int slot;

  /// -1 or 1: which side of a shared slot, for partners.
  int side;
  String? partner;
  double union;

  /// When the partners' lines come apart again, if they do.
  double? unionEnd;

  /// The slot of the parent this line branches out of.
  int? from;

  bool aliveAt(double t) => start <= t && (end == null || end! >= t);
}

class LineMemory {
  const LineMemory({required this.entryId, required this.who, required this.t, required this.when, required this.text});

  final String entryId;
  final String who;
  final double t;
  final String when;
  final String text;
}

class LinesData {
  LinesData({
    required this.minT,
    required this.nowT,
    required this.slots,
    required this.people,
    required this.memories,
    required this.youId,
    required this.youStart,
  });

  final double minT;
  final double nowT;
  final int slots;
  final List<LinePerson> people;

  /// Oldest first.
  final List<LineMemory> memories;
  final String youId;
  final double youStart;

  late final Map<String, LinePerson> byId = {for (final p in people) p.id: p};
}

/// Lays out everyone's lines from the diary. [extra] adds connections that
/// aren't saved yet (to preview them); [now] is for tests.
LinesData buildLines(DiaryStore store, {List<Connection> extra = const [], DateTime? now}) {
  final nowT = yearOf(now ?? DateTime.now());
  final people = store.people;
  final conns = [...store.connections, ...extra];
  final entries = store.entries;

  // Earliest memory with each person, to start a line with no date.
  final firstMemory = <String, double>{};
  for (final e in entries) {
    for (final id in e.people) {
      firstMemory[id] = math.min(firstMemory[id] ?? double.infinity, e.t);
    }
  }
  final you = store.you;
  double startOf(Person p) {
    final s = p.since?.t;
    if (s != null) return s;
    if (p.isYou) return entries.isEmpty ? nowT - 1 : math.min(nowT - 1, entries.last.t);
    var best = firstMemory[p.id] ?? double.infinity;
    for (final x in conns) {
      if (x.involves(p.id) && x.since != null) best = math.min(best, x.since!.t);
    }
    return best.isFinite ? math.min(best, nowT - .5) : nowT - 1;
  }

  final lines = <String, LinePerson>{};
  for (final p in people) {
    final start = startOf(p);
    var end = p.left != null ? (p.leftAt?.t ?? nowT) : null;
    if (end != null && end < start) end = start;
    lines[p.id] = LinePerson(id: p.id, name: p.name, color: p.color, start: start, end: end, slot: 0);
  }

  // Partners share a slot; each person twines with one partner at most
  // (the first, by when it began).
  final partners = [for (final c in conns) if (c.kind == Kind.partner && lines.containsKey(c.a) && lines.containsKey(c.b)) c]
    ..sort((x, y) => (x.since?.t ?? 0).compareTo(y.since?.t ?? 0));
  final unitOf = <String, int>{};
  final units = <List<String>>[];
  for (final c in partners) {
    if (unitOf.containsKey(c.a) || unitOf.containsKey(c.b)) continue;
    final a = lines[c.a]!, b = lines[c.b]!;
    // You on the left of your pair; otherwise the older line.
    final first = c.b == you.id || (c.a != you.id && b.start < a.start) ? b : a;
    final second = first == a ? b : a;
    first
      ..side = -1
      ..partner = second.id;
    second
      ..side = 1
      ..partner = first.id;
    final union = c.since?.t ?? math.max(a.start, b.start);
    var stop = c.until?.t;
    for (final e in [a.end, b.end]) {
      if (e != null) stop = math.min(stop ?? e, e);
    }
    for (final l in [a, b]) {
      l
        ..union = union
        ..unionEnd = stop;
    }
    unitOf[c.a] = unitOf[c.b] = units.length;
    units.add([first.id, second.id]);
  }
  for (final p in people) {
    if (unitOf.containsKey(p.id)) continue;
    unitOf[p.id] = units.length;
    units.add([p.id]);
  }

  // Order the slots: family trees first, each parent followed by their
  // children (oldest first); everyone else after, by when they arrived.
  final parentsOf = <String, List<String>>{};
  final childrenOf = <String, List<String>>{};
  final siblingsOf = <String, List<String>>{};
  for (final c in conns) {
    if (!lines.containsKey(c.a) || !lines.containsKey(c.b)) continue;
    if (c.kind == Kind.parent) {
      (parentsOf[c.b] ??= []).add(c.a);
      (childrenOf[c.a] ??= []).add(c.b);
    } else if (c.kind == Kind.sibling) {
      (siblingsOf[c.a] ??= []).add(c.b);
      (siblingsOf[c.b] ??= []).add(c.a);
    }
  }
  double unitStart(int u) => units[u].map((id) => lines[id]!.start).reduce(math.min);
  int rank(int u) {
    final g = units[u].map((id) => store.person(id)!.group);
    return g.any((g) => g == PersonGroup.family || g == PersonGroup.you) ? 0 : 1;
  }

  bool hasParentUnit(int u) => units[u].any((id) => (parentsOf[id] ?? const []).any((p) => unitOf[p] != u));
  final order = <int>[];
  final seen = <int>{};
  void visit(int u) {
    if (!seen.add(u)) return;
    order.add(u);
    final kids = <int>{
      for (final id in units[u])
        for (final k in childrenOf[id] ?? const <String>[]) unitOf[k]!,
    }..remove(u);
    for (final k in kids.toList()..sort((x, y) => unitStart(x).compareTo(unitStart(y)))) {
      visit(k);
    }
    final sibs = <int>{
      for (final id in units[u])
        for (final s in siblingsOf[id] ?? const <String>[]) unitOf[s]!,
    }..remove(u);
    for (final s in sibs.toList()..sort((x, y) => unitStart(x).compareTo(unitStart(y)))) {
      visit(s);
    }
  }

  final roots = [for (var u = 0; u < units.length; u++) if (!hasParentUnit(u)) u]
    ..sort((x, y) {
      final r = rank(x).compareTo(rank(y));
      return r != 0 ? r : unitStart(x).compareTo(unitStart(y));
    });
  for (final r in roots) {
    visit(r);
  }
  for (var u = 0; u < units.length; u++) {
    visit(u); // cycles, if anyone made one
  }
  for (var i = 0; i < order.length; i++) {
    for (final id in units[order[i]]) {
      lines[id]!.slot = i;
    }
  }

  // Children branch out of a parent whose line is there when theirs starts.
  for (final l in lines.values) {
    for (final pid in parentsOf[l.id] ?? const <String>[]) {
      final p = lines[pid]!;
      if (p.slot != l.slot && p.start < l.start && (p.end == null || p.end! > l.start)) {
        l.from = p.slot;
        break;
      }
    }
  }

  // Memories: a bead on the line of everyone in the entry.
  final mems = <LineMemory>[];
  for (final e in entries.reversed) {
    for (final id in e.people) {
      final l = lines[id];
      if (l == null) continue;
      final t = e.t.clamp(l.start, l.end ?? nowT).toDouble();
      mems.add(LineMemory(entryId: e.id, who: id, t: t, when: e.date.label, text: e.text.trim()));
    }
  }

  final youLine = lines[you.id]!;
  var minT = youLine.start - 4;
  if (mems.isNotEmpty) minT = math.min(minT, mems.first.t - 1);
  for (final l in lines.values) {
    final p = store.person(l.id)!;
    if (p.group != PersonGroup.family && !p.isYou) minT = math.min(minT, l.start - 1);
  }
  minT = math.min(minT.floorToDouble(), nowT - 2);

  return LinesData(
    minT: minT,
    nowT: nowT,
    slots: math.max(1, units.length),
    people: [for (final u in order) for (final id in units[u]) lines[id]!],
    memories: mems,
    youId: you.id,
    youStart: youLine.start,
  );
}
