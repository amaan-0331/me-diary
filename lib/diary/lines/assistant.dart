import 'dart:convert';
import 'dart:ui' show Color;

import '../model.dart';
import '../store.dart';

/// Filling in your lines with an AI assistant: Me gives you instructions
/// to paste into a chat with one, the assistant asks about the people in
/// your life and writes a small JSON reply, and you paste that back. Me
/// talks to no assistant itself; the text goes only where you paste it.

/// The most people one reply can add.
const maxReplyPeople = 500;

/// The instructions to copy, ending with what's already on your lines so
/// the assistant can build on it.
String assistantInstructions(DiaryStore store) {
  final you = store.you;
  final others = [for (final p in store.people) if (!p.isYou && p.name.trim().isNotEmpty) p];
  final known = {you.id, for (final p in others) p.id};
  final now = <String, Object?>{
    'you': {
      'name': you.name,
      if (you.since != null) 'born': replyDate(you.since!),
    },
    'people': [
      for (final p in others)
        {
          'id': p.id,
          'name': p.name,
          if (p.nickname != null) 'nickname': p.nickname,
          'group': p.group.name,
          if (p.since != null) (p.sinceWord == 'Born' ? 'born' : 'met'): replyDate(p.since!),
          if (p.left == Left.passed) 'died': p.leftAt == null ? true : replyDate(p.leftAt!),
          if (p.left == Left.drifted) 'drifted': p.leftAt == null ? true : replyDate(p.leftAt!),
        },
    ],
    'connections': [
      for (final c in store.connections)
        if (known.contains(c.a) && known.contains(c.b))
          {
            'kind': c.kind.name,
            'a': c.a == you.id ? 'you' : c.a,
            'b': c.b == you.id ? 'you' : c.b,
            if (c.label != null) 'label': c.label,
            if (c.since != null) 'since': replyDate(c.since!),
            if (c.until != null) 'until': replyDate(c.until!),
          },
    ],
  };
  final named = you.name.trim().isNotEmpty && you.name != 'You';
  // Who you are, so the assistant doesn't ask again.
  final me = !named
      ? null
      : 'I’m ${you.name}${you.since == null ? '' : ', born ${replyDate(you.since!)}'}. '
          '${you.since == null ? 'Ask only when I was born, then' : 'Don’t ask my name or birth again:'} go on to my people.';
  final already = others.isEmpty
      ? (me == null ? 'Nobody yet: only the person you are helping. Start from the beginning.' : 'Nobody yet but me. $me')
      : '${me == null ? '' : '$me\n\n'}These are already on their lines. Do not add them again. Use their `id` to connect new people to '
          'them, and repeat someone only to change something about them.\n\n'
          '```json\n${const JsonEncoder.withIndent('  ').convert(now)}\n```';
  return _guide.replaceFirst('{{already}}', already);
}

/// A date the way replies write it: 2003, "2003-05", "2003-05-17",
/// "early 2003", "around 2003".
Object replyDate(FuzzyDate d) {
  String two(int n) => n.toString().padLeft(2, '0');
  return switch (d.precision) {
    DatePrecision.day => '${d.year}-${two(d.month!)}-${two(d.day!)}',
    DatePrecision.month => '${d.year}-${two(d.month!)}',
    DatePrecision.around => 'around ${d.year}',
    DatePrecision.year => switch (d.part) {
        null => d.year,
        final YearPart p => '${p == YearPart.middle ? 'mid' : p.name} ${d.year}',
      },
  };
}

/// Reads a reply date, or null when there isn't one. Throws a
/// [FormatException] for something that isn't a date.
FuzzyDate? readReplyDate(Object? v) {
  if (v == null || v == false || v == true) return null;
  if (v is num) {
    if (v != v.roundToDouble()) throw FormatException('“$v” isn’t a year');
    return _year(v.toInt(), null);
  }
  if (v is! String) throw FormatException('“$v” isn’t a date');
  final s = v.trim().toLowerCase();
  if (s.isEmpty || s == 'null' || s == 'unknown') return null;
  final full = RegExp(r'^(\d{4})(?:-(\d{1,2})(?:-(\d{1,2}))?)?$').firstMatch(s);
  if (full != null) {
    final y = int.parse(full[1]!);
    final m = full[2] == null ? null : int.parse(full[2]!);
    final d = full[3] == null ? null : int.parse(full[3]!);
    if (m == null) return _year(y, null);
    if (m < 1 || m > 12) throw FormatException('“$v” has no month $m');
    if (d == null) return FuzzyDate.month(y, m);
    if (d < 1 || d > DateTime(y, m + 1, 0).day) throw FormatException('“$v” isn’t a day');
    return FuzzyDate.day(y, m, d);
  }
  final loose = RegExp(r'^(early|mid|middle|late|around|about|circa|c\.|~)\s*(\d{4})$').firstMatch(s);
  if (loose != null) {
    final y = int.parse(loose[2]!);
    return switch (loose[1]) {
      'early' => _year(y, YearPart.early),
      'mid' || 'middle' => _year(y, YearPart.middle),
      'late' => _year(y, YearPart.late),
      _ => FuzzyDate.around(y),
    };
  }
  throw FormatException('“$v” isn’t a date Me can read');
}

FuzzyDate _year(int y, YearPart? part) {
  if (y < 1000 || y > 9999) throw FormatException('“$y” isn’t a year');
  return FuzzyDate.year(y, part);
}

bool _inFuture(FuzzyDate d, DateTime now) => DateTime(d.year, d.month ?? 1, d.day ?? 1).isAfter(now);

/// Someone in the reply: new, or already on your lines with changes.
class ReplyPerson {
  ReplyPerson({required this.key, this.existing, required this.name, this.nickname, required this.group, this.since, this.left, this.leftAt, this.color});

  /// What the reply calls them, for its connections.
  final String key;

  /// Their id, when they're already on your lines.
  final String? existing;
  final String name;
  final String? nickname;
  final PersonGroup group;
  final FuzzyDate? since;
  final Left? left;
  final FuzzyDate? leftAt;
  final Color? color;

  /// For someone already there: what the reply changes, said briefly.
  final List<String> changes = [];

  /// Someone new who has the name of someone already there.
  bool sameName = false;

  bool get isNew => existing == null;

  /// "Family · born 1970", "Friend · met 2007, drifted apart 2016".
  String get summary {
    final bits = [
      switch (group) { PersonGroup.family => 'Family', PersonGroup.friend => 'Friend', _ => 'Other' },
      [
        if (since != null) '${group == PersonGroup.family ? 'born' : 'met'} ${since!.label}',
        if (left != null) '${left == Left.passed ? 'passed away' : 'drifted apart'}${leftAt == null ? '' : ' ${leftAt!.label}'}',
      ].join(', '),
    ];
    return bits.where((b) => b.isNotEmpty).join(' · ');
  }
}

/// A connection in the reply, between two of its keys (or "you", or the
/// id of someone already there).
class ReplyLink {
  const ReplyLink({required this.a, required this.b, required this.kind, this.label, this.since, this.until});

  final String a;
  final String b;
  final Kind kind;
  final String? label;
  final FuzzyDate? since;
  final FuzzyDate? until;
}

/// What a pasted reply would do, read but not yet made.
class AssistantReply {
  AssistantReply({required this.youName, required this.youBorn, required this.people, required this.links, required this.leftOut, required this.already});

  /// Changes to you, if the reply has any.
  final String? youName;
  final FuzzyDate? youBorn;

  /// Everyone new, then everyone with changes.
  final List<ReplyPerson> people;
  final List<ReplyLink> links;

  /// What couldn't be used, and why.
  final List<String> leftOut;

  /// Connections the reply has that are already on your lines.
  final int already;

  List<ReplyPerson> get added => [for (final p in people) if (p.isNew) p];
  List<ReplyPerson> get changed => [for (final p in people) if (!p.isNew) p];

  /// What changes for you, said briefly.
  List<String> get youChanges => [
        if (youName != null) 'Name: $youName',
        if (youBorn != null) 'Born ${youBorn!.label}',
      ];

  bool get isEmpty => people.isEmpty && links.isEmpty && youChanges.isEmpty;

  /// The same reply without the people under [keys] (unticked while
  /// checking it) or any connection of theirs.
  AssistantReply without(Set<String> keys) => keys.isEmpty
      ? this
      : AssistantReply(
          youName: youName,
          youBorn: youBorn,
          people: [for (final p in people) if (!keys.contains(p.key)) p],
          links: [for (final l in links) if (!keys.contains(l.a) && !keys.contains(l.b)) l],
          leftOut: leftOut,
          already: already,
        );

  /// Makes the changes in [store] (the real one, or a draft for a preview)
  /// and returns the ids of everyone it touched. [ids] is filled in with
  /// the id each of the reply's people got.
  Set<String> applyTo(DiaryStore store, {Map<String, String>? ids}) {
    final you = store.you;
    ids ??= {};
    ids.addAll({'you': you.id, you.id: you.id});
    final touched = <String>{};
    if (youName != null || youBorn != null) {
      if (youName != null) you.name = youName!;
      if (youBorn != null) you.since = youBorn;
      store.putPerson(you);
      touched.add(you.id);
    }
    for (final r in people) {
      final Person p;
      if (r.existing case final id?) {
        final had = store.person(id);
        if (had == null) continue;
        p = had
          ..name = r.name
          ..setNickname(r.nickname)
          ..group = r.group
          ..since = r.since
          ..left = r.left
          ..leftAt = r.leftAt;
        if (r.color != null) p.color = r.color!;
        store.putPerson(p);
      } else {
        p = store.addPerson(r.name, group: r.group, color: r.color, since: r.since)
          ..setNickname(r.nickname)
          ..left = r.left
          ..leftAt = r.leftAt;
        if (r.left != null || p.nickname != null) store.putPerson(p);
      }
      ids[r.key] = p.id;
      touched.add(p.id);
    }
    for (final l in links) {
      final a = ids[l.a] ?? (store.person(l.a)?.id), b = ids[l.b] ?? (store.person(l.b)?.id);
      if (a == null || b == null) continue;
      store.connect(a, b, l.kind, label: l.label, since: l.since, until: l.until);
      touched
        ..add(a)
        ..add(b);
    }
    return touched;
  }
}

/// The JSON object in a pasted text (a reply, or family's people).
Map<String, Object?> replyJson(String text) => _json(text);

/// Finds the JSON in a pasted reply: the code block, else everything from
/// the first brace to the last.
Map<String, Object?> _json(String text) {
  final fence = RegExp(r'```[a-zA-Z]*\s*\n([\s\S]*?)```').allMatches(text).map((m) => m[1]!).where((b) => b.contains('{')).firstOrNull;
  var body = fence ?? text;
  final start = body.indexOf('{'), end = body.lastIndexOf('}');
  if (start < 0 || end < start) {
    throw const FormatException('That doesn’t look like the assistant’s reply. Paste the code block it gave you.');
  }
  body = body.substring(start, end + 1);
  Object? decoded;
  try {
    decoded = jsonDecode(body);
  } on FormatException {
    // Assistants sometimes leave a comma before a closing bracket.
    try {
      decoded = jsonDecode(body.replaceAllMapped(RegExp(r',(\s*[}\]])'), (m) => m[1]!));
    } on FormatException {
      throw const FormatException('The reply is cut short or isn’t quite JSON. Ask the assistant to give the whole file again, in one code block.');
    }
  }
  if (decoded is! Map) throw const FormatException('That doesn’t look like the assistant’s reply. Paste the code block it gave you.');
  return decoded.cast();
}

/// Reads a pasted reply against what's on your lines now. Throws a
/// [FormatException] with a message to show when there's nothing usable.
AssistantReply readReply(DiaryStore store, String text, {DateTime? now}) {
  final today = now ?? DateTime.now();
  final json = _json(text);
  final leftOut = <String>[];
  final you = store.you;

  String clean(Object? v) {
    final s = v is String ? v.trim().replaceAll(RegExp(r'\s+'), ' ') : (v is num ? '$v' : '');
    return s.length > 80 ? s.substring(0, 80).trim() : s;
  }

  FuzzyDate? date(Object? v, String what) {
    try {
      final d = readReplyDate(v);
      if (d != null && _inFuture(d, today)) {
        leftOut.add('$what: ${d.label} is still to come');
        return null;
      }
      return d;
    } on FormatException catch (e) {
      leftOut.add('$what: ${e.message}');
      return null;
    }
  }

  // You.
  String? youName;
  FuzzyDate? youBorn;
  if (json['you'] case final Map y) {
    final n = clean(y['name']);
    if (n.isNotEmpty && n != you.name && n.toLowerCase() != 'you') youName = n;
    final b = date(y['born'] ?? y['since'], 'Your birth');
    if (b != null && b != you.since) youBorn = b;
  }

  // Connections first, raw: a missing group is read from them.
  final rawLinks = [for (final c in (json['connections'] is List ? json['connections'] as List : const [])) if (c is Map) c.cast<String, Object?>()];
  String key(Object? v) => v == null ? '' : (v is num ? v.toInt().toString() : '$v').trim();

  // People.
  final rawPeople = [for (final p in (json['people'] is List ? json['people'] as List : const [])) if (p is Map) p.cast<String, Object?>()];
  if (rawPeople.length > maxReplyPeople) {
    leftOut.add('Everyone after the first $maxReplyPeople people');
    rawPeople.removeRange(maxReplyPeople, rawPeople.length);
  }
  final people = <ReplyPerson>[];
  final keys = <String, ReplyPerson>{};
  final byName = <String, List<Person>>{};
  for (final p in store.people) {
    for (final n in {p.name.trim().toLowerCase(), if (p.nickname != null) p.nickname!.trim().toLowerCase()}) {
      (byName[n] ??= []).add(p);
    }
  }
  for (final (i, raw) in rawPeople.indexed) {
    final k = key(raw['id']).isEmpty ? '#$i' : key(raw['id']);
    if (k == 'you' || k == you.id) continue;
    final had = store.person(k);
    final name = clean(raw['name']).isEmpty ? (had?.name ?? '') : clean(raw['name']);
    if (name.isEmpty) {
      leftOut.add('Someone with no name${k.startsWith('#') ? '' : ' (“$k”)'}');
      continue;
    }
    if (keys.containsKey(k)) {
      leftOut.add('$name: a second person with the id “$k”');
      continue;
    }
    final kinds = {
      for (final c in rawLinks)
        if (key(c['a']) == k || key(c['b']) == k) Kind.values.asNameMap()[c['kind'] ?? c['type']],
    };
    final group = switch (clean(raw['group']).toLowerCase()) {
          'family' || 'relative' || 'relatives' => PersonGroup.family,
          'friend' || 'friends' => PersonGroup.friend,
          'other' || 'others' => PersonGroup.other,
          _ => null,
        } ??
        had?.group ??
        (kinds.any((x) => x == Kind.parent || x == Kind.partner || x == Kind.sibling)
            ? PersonGroup.family
            : kinds.contains(Kind.friend)
                ? PersonGroup.friend
                : PersonGroup.other);
    final born = date(raw['born'], '$name’s birth');
    final met = date(raw['met'] ?? raw['since'], 'When you met $name');
    final since = group == PersonGroup.family ? (born ?? met) : (met ?? born);
    final died = raw['died'] ?? raw['passed'];
    final drifted = raw['drifted'] ?? raw['driftedApart'];
    final left = died != null && died != false
        ? Left.passed
        : drifted != null && drifted != false
            ? Left.drifted
            : null;
    final leftAt = left == null ? null : date(left == Left.passed ? died : drifted, left == Left.passed ? 'When $name passed away' : 'When you and $name drifted apart');
    final color = _color(raw['color']);
    // Someone already there keeps a nickname the reply doesn't mention.
    final nick = raw.containsKey('nickname') ? clean(raw['nickname']) : (had?.nickname ?? '');

    final r = ReplyPerson(
      key: k,
      existing: had?.id,
      name: name,
      nickname: nick.isEmpty || nick.toLowerCase() == name.toLowerCase() ? null : nick,
      group: group,
      // Someone already there keeps what the reply doesn't mention.
      since: had != null && !raw.containsKey('born') && !raw.containsKey('met') && !raw.containsKey('since') ? had.since : since,
      left: had != null && !raw.containsKey('died') && !raw.containsKey('passed') && !raw.containsKey('drifted') && !raw.containsKey('driftedApart')
          ? had.left
          : left,
      leftAt: had != null && !raw.containsKey('died') && !raw.containsKey('passed') && !raw.containsKey('drifted') && !raw.containsKey('driftedApart')
          ? had.leftAt
          : leftAt,
      color: color,
    );
    if (had != null) {
      if (r.name != had.name) r.changes.add('Name: ${r.name}');
      if (r.nickname != had.nickname) r.changes.add(r.nickname == null ? 'No nickname' : 'Called ${r.nickname}');
      if (r.group != had.group) r.changes.add('Now in ${r.group.title}');
      if (r.since != had.since) r.changes.add(r.since == null ? 'No start date' : '${r.group == PersonGroup.family ? 'Born' : 'Met'} ${r.since!.label}');
      if (r.left != had.left || r.leftAt != had.leftAt) {
        r.changes.add(switch (r.left) {
          null => 'Still here',
          final l => '${l.label}${r.leftAt == null ? '' : ' ${r.leftAt!.label}'}',
        });
      }
      if (color != null && color != had.color) r.changes.add('New colour');
      keys[k] = r;
      if (r.changes.isNotEmpty) people.add(r);
    } else {
      r.sameName = byName.containsKey(name.toLowerCase()) || (r.nickname != null && byName.containsKey(r.nickname!.toLowerCase()));
      keys[k] = r;
      people.add(r);
    }
  }
  // New people first, the way they were given.
  people.sort((x, y) => (x.isNew ? 0 : 1).compareTo(y.isNew ? 0 : 1));

  // Who a connection means: a key from the reply, you, someone already
  // there by id, or else by name when that's unambiguous.
  String? resolve(String k) {
    if (k.isEmpty) return null;
    if (k.toLowerCase() == 'you' || k == '0' && !keys.containsKey('0') || k == you.id) return 'you';
    if (keys.containsKey(k)) return k;
    if (store.person(k) != null) return k;
    final lower = k.toLowerCase();
    final inReply = [for (final r in keys.values) if (r.name.toLowerCase() == lower || r.nickname?.toLowerCase() == lower) r.key];
    if (inReply.length == 1) return inReply.single;
    final there = byName[lower];
    if (inReply.isEmpty && there != null && there.length == 1) return there.single.isYou ? 'you' : there.single.id;
    return null;
  }

  String nameOf(String k) => k == 'you' ? 'you' : (keys[k]?.name ?? store.person(k)?.name ?? k);
  String idOf(String k) => k == 'you' ? you.id : (keys[k]?.existing ?? k);

  final links = <ReplyLink>[];
  var already = 0;
  bool same(Connection c, String a, String b, Kind kind, FuzzyDate? since) {
    if (c.kind != kind) return false;
    final pair = kind == Kind.parent ? c.a == a && c.b == b : (c.a == a && c.b == b) || (c.a == b && c.b == a);
    return pair && (c.since == null || since == null || c.since == since);
  }

  for (final raw in rawLinks) {
    final kindName = clean(raw['kind'] ?? raw['type']).toLowerCase();
    final kind = switch (kindName) {
      'child' => Kind.parent,
      'relative' => Kind.other,
      _ => Kind.values.asNameMap()[kindName],
    };
    var ak = resolve(key(raw['a'])), bk = resolve(key(raw['b']));
    if (kind == null) {
      leftOut.add('A connection of a kind Me doesn’t have (“$kindName”)');
      continue;
    }
    if (ak == null || bk == null) {
      final missing = ak == null ? key(raw['a']) : key(raw['b']);
      leftOut.add('A ${kind.label.toLowerCase()} connection to “$missing”, who isn’t in the reply');
      continue;
    }
    // "child": a is the child of b.
    if (kindName == 'child') (ak, bk) = (bk, ak);
    if (idOf(ak) == idOf(bk)) {
      leftOut.add('A connection from ${nameOf(ak)} to ${nameOf(ak)}');
      continue;
    }
    final what = '${nameOf(ak)} & ${nameOf(bk)}';
    final spans = kind != Kind.parent;
    final since = spans ? date(raw['since'] ?? raw['from'], '$what since') : null;
    final until = date(raw['until'] ?? raw['to'], '$what until');
    if (since != null && until != null && until.t < since.t) {
      leftOut.add('$what: it ends before it begins, so the end is left off');
    }
    final link = ReplyLink(
      a: ak,
      b: bk,
      kind: kind,
      label: kind == Kind.other ? (clean(raw['label']).isEmpty ? (kindName == 'relative' ? 'Relative' : null) : clean(raw['label'])) : null,
      since: since,
      until: since != null && until != null && until.t < since.t ? null : until,
    );
    final a = idOf(ak), b = idOf(bk);
    if (store.connections.any((c) => same(c, a, b, kind, since))) {
      already++;
      continue;
    }
    if (links.any((l) => same(Connection(id: '', a: idOf(l.a), b: idOf(l.b), kind: l.kind, since: l.since), a, b, kind, since))) continue;
    links.add(link);
  }

  // Someone new with no connection would have a line that joins nothing,
  // so they join you: a friend as a friend, anyone else as someone you know.
  final linked = {for (final l in links) ...[l.a, l.b]};
  for (final r in people) {
    if (r.isNew && !linked.contains(r.key)) {
      links.add(ReplyLink(
        a: 'you',
        b: r.key,
        kind: r.group == PersonGroup.friend ? Kind.friend : Kind.other,
        label: r.group == PersonGroup.family ? 'Relative' : null,
      ));
    }
  }

  final reply = AssistantReply(youName: youName, youBorn: youBorn, people: people, links: links, leftOut: leftOut, already: already);
  if (reply.isEmpty && already == 0 && leftOut.isEmpty) {
    throw const FormatException('The reply has nobody in it yet. Answer the assistant’s questions, then paste the code block it gives you.');
  }
  return reply;
}

Color? _color(Object? v) {
  if (v is! String) return null;
  final s = v.trim().toLowerCase();
  for (final (c, name) in personColors) {
    if (name.toLowerCase() == s) return c;
  }
  final hex = RegExp(r'^#?([0-9a-f]{6})$').firstMatch(s);
  return hex == null ? null : Color(0xFF000000 | int.parse(hex[1]!, radix: 16));
}

const _guide = r'''
# Help me fill in my Life in the Me app

You are helping me add the people in my life to **Life**, a part of the Me app on my phone. Life draws each person as a coloured line on a timeline that runs through the years. Please read all of this first, then follow "What to do".

## How Life works

- My own line runs from when I was born.
- Everyone else's line starts when they were born (family) or when I met them (friends and others), and ends if they passed away or we drifted apart.
- Partners' lines twine together from when they got together, and come apart again if they separated.
- A child's line branches out of a parent's line.
- Friends and others sit beside my line, linked to it.

The Me app keeps everything on my phone. You can't add anything to it yourself: you write a small JSON file, I copy it, and the Me app picks it up when I go back to it. It shows me everyone it will add before anything changes.

## What to do

1. Tell me in a sentence or two what's going to happen: you'll ask about the people in my life, a few at a time, then give me something to paste into the Me app. A year is enough for any date; a month or a day is welcome when I know it.
2. Ask my name and when I was born, unless it's already below.
3. Then ask about people a few at a time, roughly in this order:
   - my parents, and when they got together;
   - brothers and sisters;
   - grandparents and other relatives who matter to me;
   - partners, past and present: when we got together, and when it ended if it did;
   - children;
   - friends: when we met, and when we drifted apart if we did;
   - anyone else with a place in my story (a teacher, a mentor, a neighbour).
4. For each person, ask their name and, if I call them something else, what (a nickname like "Yus", or "Mum"). Either one alone is fine. Then ask when they were born, and if they have passed away, when.
5. Never invent a date, and never make one more exact than I gave it. "Sometime in 2003" is `2003`; "early 2003" is `"early 2003"`; "around 2003" is `"around 2003"`. Leave out a date I don't know.
6. Ask twice for one kind of date: when I met a friend, and when I got together with a partner. Without it, a friend's line has nowhere to start. If I'm unsure, ask for my best guess at the year and say why; the guess is mine to make, not yours.
7. Before writing the file, read back a short list of everyone with their dates and ask if anything is wrong or missing.
8. Give me the file in a single code block, with nothing else inside it. Then tell me: copy it (or share it to the Me app) and go back to Me. Me finds it by itself and shows me everyone to check before adding.
9. Offer to add more later. When I come back with fresh instructions from the Me app, they will list everyone already on my lines; then write only who and what is new or changed.

Keep it light. This is my family and my friends, and some of them have died. Don't press for anything I'd rather leave out.

## The file

An example, for a made-up person:

```json
{
  "me": "lines",
  "you": { "name": "Noor", "born": "1994-08" },
  "people": [
    { "id": "mum", "name": "Mum", "group": "family", "born": 1966 },
    { "id": "dad", "name": "Dad", "group": "family", "born": 1962, "died": "2020-11" },
    { "id": "nana", "name": "Nana", "group": "family", "born": 1941, "died": 2015 },
    { "id": "idris", "name": "Idris", "group": "family", "born": "1997-02-14" },
    { "id": "yusuf", "name": "Yusuf", "nickname": "Yus", "group": "family", "born": 1993 },
    { "id": "maya", "name": "Maya", "group": "family", "born": "2022-05-30" },
    { "id": "hana", "name": "Hana", "group": "friend", "met": 2006 },
    { "id": "theo", "name": "Theo", "group": "friend", "met": "early 2012", "drifted": 2018 },
    { "id": "ms-okafor", "name": "Ms Okafor", "group": "other", "met": 2008 }
  ],
  "connections": [
    { "kind": "partner", "a": "mum", "b": "dad", "since": 1989 },
    { "kind": "parent", "a": "mum", "b": "you" },
    { "kind": "parent", "a": "dad", "b": "you" },
    { "kind": "parent", "a": "mum", "b": "idris" },
    { "kind": "parent", "a": "dad", "b": "idris" },
    { "kind": "parent", "a": "nana", "b": "mum" },
    { "kind": "partner", "a": "you", "b": "yusuf", "since": "2017-06" },
    { "kind": "parent", "a": "you", "b": "maya" },
    { "kind": "parent", "a": "yusuf", "b": "maya" },
    { "kind": "friend", "a": "you", "b": "hana", "since": 2006 },
    { "kind": "friend", "a": "you", "b": "theo", "since": "early 2012", "until": 2018 },
    { "kind": "other", "a": "you", "b": "ms-okafor", "label": "Teacher", "since": 2008 }
  ]
}
```

### Fields

- `"me": "lines"` marks the file as one for the Me app.
- `you`: my `name` and when I was `born`. I'm `"you"` wherever a connection names me.
- `people`: everyone else.
  - `id`: a short key of your own (`"mum"`, `"theo"`), different for each person, used by the connections. For someone already on my lines, use the `id` listed below.
  - `name`: their name ("Yusuf"), or what I call them if that's all I give ("Mum"). Up to 80 characters.
  - `nickname`: what I call them, only when it's different from `name` ("Yus"). The Me app puts it on their line and on my diary entries. Optional; for someone already on my lines, leaving it out keeps the one they have.
  - `group`: `"family"` (relatives, partners, children), `"friend"`, or `"other"` (teachers, colleagues, neighbours…).
  - `born` for family, `met` for friends and others: where their line starts.
  - `died`, for someone who has passed away; `drifted`, for someone I lost touch with. Their line ends there. Leave both out for someone who is still in my life.
  - `color` is optional. Leave it out and the Me app picks one. If I ask for one: `"pink"`, `"coral"`, `"orange"`, `"sand"`, `"lime"`, `"teal"`, `"sky"`, `"blue"` or `"violet"`.
- `connections`: each joins two people, `a` and `b`, by `id`.
  - `"parent"`: `a` is a parent of `b`. No dates. Give each child a connection from every parent I mention, including when the child is me.
  - `"partner"`: `since` they got together, `until` they separated, if they did. Their lines twine between the two.
  - `"sibling"`: only for a brother or sister whose parents aren't on my lines. When the parents are there, parent connections already make them siblings.
  - `"friend"`: `since` we met, `until` we drifted apart, if we did.
  - `"other"`: anything else, with a `label` in my words ("Teacher", "Cousin", "Mentor").

### Dates

Write each date only as exactly as I know it:

- a year, as a number: `2003`
- a month: `"2003-05"`
- a day: `"2003-05-17"`
- part of a year: `"early 2003"`, `"mid 2003"`, `"late 2003"`
- a rough year: `"around 2003"`

Leave a date out when I don't know it. No date may be in the future.

## Things that follow from how Life works

- Ancestors who died before I was born still get a line for their own lifetime: give each a `born`, a `died` and a `parent` connection to their child.
- Someone who was a friend first and a partner later has both connections, each with its own `since`.
- Someone who left and came back has two connections of the same kind, one for each stretch.
- A death needs only a `died` date; their connections don't need an `until`.
- Everyone needs at least one connection, or the Me app leaves them out.

## Before you hand it over

Check that:

- every `a` and `b` is `"you"` or the `id` of someone in `people` or listed below;
- no connection joins someone to themselves;
- every new person has at least one connection;
- every friend and partner connection has a `since` unless I couldn't give even a rough year;
- no date is more exact than I said, none is in the future, and nothing ends before it begins;
- it's plain JSON, with no comments.

The Me app shows anything it can't use, so I can ask you to fix it.

## Privacy

What I tell you is about real people, most of whom aren't part of this conversation. Use it only to write this file.

## Already on my lines

{{already}}
''';
