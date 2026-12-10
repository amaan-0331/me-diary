import 'dart:convert';

import '../model.dart';
import '../store.dart';
import 'assistant.dart';

/// Your people, to send to someone who also uses Me, so they don't type
/// them in again: the people you pick ([only]; your family when not given)
/// and how they're connected. Never an entry, a photo or a place.
///
/// It's a message with the file in a code block, like an assistant's reply,
/// and it comes in the same ways: shared to Me, or copied. The person who
/// gets it says which one of the people they are, and everyone is placed
/// around them ([FamilyFile.replyFor]).
String familyMessage(DiaryStore store, {Set<String>? only}) {
  final you = store.you;
  final family = [
    for (final p in store.people)
      if (!p.isYou && p.name.trim().isNotEmpty && (only == null ? p.group == PersonGroup.family : only.contains(p.id))) p,
  ];
  final ids = {you.id, for (final p in family) p.id};
  String key(String id) => id == you.id ? _sender : id;
  final json = <String, Object?>{
    'me': 'people',
    'from': you.called,
    'people': [
      {'id': _sender, 'name': you.name, if (you.nickname != null) 'nickname': you.nickname, if (you.since != null) 'born': replyDate(you.since!)},
      for (final p in family)
        {
          'id': p.id,
          'name': p.name,
          if (p.nickname != null) 'nickname': p.nickname,
          'group': p.group.name,
          // When a friend and you met is yours, not theirs: only a birth goes.
          if (p.since != null && p.group == PersonGroup.family) 'born': replyDate(p.since!),
          if (p.left == Left.passed) 'died': p.leftAt == null ? true : replyDate(p.leftAt!),
        },
    ],
    'connections': [
      for (final c in store.connections)
        if (ids.contains(c.a) && ids.contains(c.b))
          {
            'kind': c.kind.name,
            'a': key(c.a),
            'b': key(c.b),
            if (c.label != null) 'label': c.label,
            if (c.since != null) 'since': replyDate(c.since!),
            if (c.until != null) 'until': replyDate(c.until!),
          },
    ],
  };
  final name = you.called == 'You' || you.called.trim().isEmpty ? 'my' : '${you.called}’s';
  return 'Here are $name people for the Me diary. Share this to Me, or copy it and open Me.\n\n'
      '```json\n${const JsonEncoder.withIndent(' ').convert(json)}\n```';
}

const _sender = 'sender';

/// What someone's called for who they are to the sender, not their name.
final _relational = RegExp(
  r'^(my )?(mum|mom|mother|mama|mummy|mommy|ammi|amma|ummi|dad|father|papa|baba|abba|abbu|daddy|nana|nani|dada|dadi|gran|granny|grandma|grandmother|grandpa|grandfather|grandad|granddad|aunt|auntie|aunty|uncle)$',
  caseSensitive: false,
);

/// A family's people, read from what was sent.
class FamilyFile {
  FamilyFile._(this.from, this.people, this._json);

  /// Who sent it: what they call themselves.
  final String from;

  /// Everyone in it, the sender first, with what the sender calls them.
  final List<({String id, String name, String? nickname, String? born})> people;

  final Map<String, Object?> _json;

  /// The file in [text], or null when it isn't one.
  static FamilyFile? read(String text) {
    final Map<String, Object?> json;
    try {
      json = replyJson(text);
    } on FormatException {
      return null;
    }
    if (json['me'] != 'people' || json['people'] is! List) return null;
    final people = [
      for (final p in json['people'] as List)
        if (p is Map && p['id'] != null && p['name'] is String)
          (
            id: '${p['id']}',
            name: p['name'] as String,
            nickname: p['nickname'] is String ? p['nickname'] as String : null,
            born: p['born'] == null || p['born'] == true ? null : '${p['born']}',
          ),
    ];
    if (people.isEmpty) return null;
    final from = json['from'] is String ? json['from'] as String : people.first.name;
    return FamilyFile._(from, people, json);
  }

  /// The file as a reply for [store] with [me] (one of [people]) as you:
  /// their name and birth become yours, and everyone else is placed
  /// around you, the sender too.
  AssistantReply replyFor(DiaryStore store, String me) {
    final mine = (_json['people'] as List).cast<Map>().firstWhere((p) => '${p['id']}' == me);
    String key(Object? id) => '$id' == me ? 'you' : '$id';
    final links = (_json['connections'] as List? ?? const []).cast<Map>();
    Set<String> parents(String id) => {for (final c in links) if (c['kind'] == 'parent' && '${c['b']}' == id) '${c['a']}'};
    // "Mum" is Mum to the sender's brothers and sisters too, not to their
    // partner: what the sender calls someone stays only for a sibling.
    final sibling = parents(me).intersection(parents(_sender)).isNotEmpty ||
        links.any((c) => c['kind'] == 'sibling' && {'${c['a']}', '${c['b']}'}.containsAll([me, _sender]));
    Map<String, Object?> person(Map p) {
      final out = p.cast<String, Object?>();
      if (!sibling && out['nickname'] is String && _relational.hasMatch(out['nickname'] as String)) {
        return {...out}..remove('nickname');
      }
      return out;
    }

    // The sender is to you what you are to them: family to their family, a
    // friend to their friend. To a friend, the sender's family is no one's
    // family: they're people the friend knows.
    final yours = '${mine['group'] ?? 'family'}';
    String group(Map p) {
      if ('${p['id']}' == _sender) return yours;
      final g = '${p['group'] ?? 'family'}';
      return yours != 'family' && g == 'family' ? 'other' : g;
    }

    final json = {
      'me': 'lines',
      'you': {'name': mine['name'], 'born': ?mine['born']},
      'people': [
        for (final p in (_json['people'] as List).cast<Map>())
          if ('${p['id']}' != me) {...person(p), 'group': group(p)},
      ],
      'connections': [
        for (final c in links) {...c.cast<String, Object?>(), 'a': key(c['a']), 'b': key(c['b'])},
      ],
    };
    final reply = readReply(store, jsonEncode(json));
    final you = store.you;
    // Only fill in your name and birth when you haven't given them yet.
    final named = you.name.trim().isNotEmpty && you.name != 'You';
    return AssistantReply(
      youName: named ? null : reply.youName,
      youBorn: you.since != null ? null : reply.youBorn,
      people: reply.people,
      links: reply.links,
      leftOut: reply.leftOut,
      already: reply.already,
    );
  }
}
