import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

enum Who {
  you,
  ai,

  /// The app's helplines, shown instead of a reply.
  crisis,

  /// The app pointing you to someone, with a lighter memory.
  nudge,
}

/// One thing said in a talk, or a card the app showed.
class TalkLine {
  TalkLine({
    required this.who,
    this.text = '',
    this.sent,
    DateTime? at,
    this.person,
    this.entry,
    this.stopped = false,
    this.fixed = false,
    this.concern = false,
    this.stats,
  }) : at = at ?? DateTime.now();

  final Who who;
  String text;

  /// For you: what the model was given (your words, and any diary note).
  final String? sent;
  final DateTime at;

  /// For a nudge: who, and the memory.
  final String? person;
  final String? entry;

  /// A reply cut short with Stop.
  bool stopped;

  /// A reply written by the app, not the model.
  bool fixed;

  /// A heavy message: helplines are shown beside the reply.
  bool concern;

  /// For a reply: how it was written (timings, never words), for the speed
  /// details.
  ReplyStats? stats;

  Map<String, Object?> toJson() => {
    'who': who.name,
    if (text.isNotEmpty) 'text': text,
    'sent': ?sent,
    'at': at.millisecondsSinceEpoch,
    'person': ?person,
    'entry': ?entry,
    if (stopped) 'stopped': true,
    if (fixed) 'fixed': true,
    if (concern) 'concern': true,
    'stats': ?stats?.toJson(),
  };

  factory TalkLine.fromJson(Map j) => TalkLine(
    who: Who.values.asNameMap()[j['who']] ?? Who.ai,
    text: j['text'] as String? ?? '',
    sent: j['sent'] as String?,
    at: DateTime.fromMillisecondsSinceEpoch(j['at'] as int),
    person: j['person'] as String?,
    entry: j['entry'] as String?,
    stopped: j['stopped'] == true,
    fixed: j['fixed'] == true,
    concern: j['concern'] == true,
    stats: j['stats'] is Map ? ReplyStats.fromMap(j['stats'] as Map) : null,
  );
}

/// How a reply was written, as the phone measured it.
class ReplyStats {
  const ReplyStats({
    this.mode = 'cpu',
    this.threads = 0,
    this.firstMs,
    this.read,
    this.readRate,
    this.wrote,
    this.writeRate,
    this.pieces = 0,
    this.ms = 0,
    this.window,
    this.max = 4096,
  });

  /// "gpu+mtp" (the graphics chip with Gemma's drafter), "gpu" or "cpu".
  final String mode;

  /// On the processor: how many threads.
  final int threads;

  /// From sending to the first word.
  final int? firstMs;

  /// Tokens it read (your message, and any diary note) and wrote, and how
  /// many a second.
  final int? read, wrote;
  final double? readRate, writeRate;

  /// Pieces as they reached the app, and how long the writing took: the
  /// speed when the phone gives no token counts.
  final int pieces, ms;

  /// How full the talk's window was after it, of [max] tokens.
  final int? window;
  final int max;

  bool get gpu => mode.startsWith('gpu');
  bool get drafter => mode == 'gpu+mtp';

  /// Tokens a second it wrote at.
  double? get rate => writeRate ?? (ms > 0 && pieces > 1 ? pieces * 1000 / ms : null);

  factory ReplyStats.fromMap(Map m) {
    int? i(String k) => (m[k] as num?)?.toInt();
    double? d(String k) => (m[k] as num?)?.toDouble();
    final window = i('tokens') ?? i('window');
    return ReplyStats(
      mode: m['mode'] as String? ?? 'cpu',
      threads: i('threads') ?? 0,
      firstMs: i('first'),
      read: i('read'),
      readRate: d('readRate'),
      wrote: i('wrote'),
      writeRate: d('writeRate'),
      pieces: i('pieces') ?? 0,
      ms: i('ms') ?? 0,
      window: window != null && window >= 0 ? window : null,
      max: i('max') ?? 4096,
    );
  }

  Map<String, Object?> toJson() => {
    'mode': mode,
    if (threads > 0) 'threads': threads,
    'first': ?firstMs,
    'read': ?read,
    'readRate': ?readRate,
    'wrote': ?wrote,
    'writeRate': ?writeRate,
    'pieces': pieces,
    'ms': ms,
    'window': ?window,
    'max': max,
  };
}

/// A talk: what was said, and the entry it started from, if any.
class SavedTalk {
  SavedTalk({required this.id, required this.started, this.about, List<TalkLine>? lines}) : lines = lines ?? [];

  final String id;
  final DateTime started;
  final String? about;
  final List<TalkLine> lines;

  bool get crisis => lines.any((l) => l.who == Who.crisis);
  bool get nudged => lines.any((l) => l.who == Who.nudge);
  int get yourMessages => lines.where((l) => l.who == Who.you).length;

  /// Your first words: the talk's name in the list.
  String get title {
    for (final l in lines) {
      if (l.who == Who.you && l.text.trim().isNotEmpty) return l.text.trim().replaceAll(RegExp(r'\s+'), ' ');
    }
    return 'A talk';
  }

  /// What the model was told so far, for carrying on: your words as sent
  /// and its replies (the app's cards and own answers left out).
  List<(String, String)> get history => [
    for (final l in lines)
      if (l.who == Who.you && !l.fixed) ('user', l.sent ?? l.text) else if (l.who == Who.ai && !l.fixed && l.text.isNotEmpty) ('model', l.text),
  ];

  Map<String, Object?> toJson() => {
    'id': id,
    'started': started.millisecondsSinceEpoch,
    'about': ?about,
    'lines': [for (final l in lines) l.toJson()],
  };

  factory SavedTalk.fromJson(Map j) => SavedTalk(
    id: j['id'] as String,
    started: DateTime.fromMillisecondsSinceEpoch(j['started'] as int),
    about: j['about'] as String?,
    lines: [for (final l in (j['lines'] as List? ?? const [])) TalkLine.fromJson(l as Map)],
  );
}

/// Talks kept on this phone (ai/talks/), one file each. Never in the diary,
/// its backups or anywhere else.
class Talks extends ChangeNotifier {
  Talks._();

  static Talks instance = Talks._();

  Directory? _dir;

  @visibleForTesting
  static void reset({Directory? dir}) => instance = Talks._().._dir = dir;

  Future<Directory> get _folder async => _dir ??= Directory('${(await getApplicationSupportDirectory()).path}/ai/talks');

  /// Newest first, read in full (talks are small).
  Future<List<SavedTalk>> all() async {
    final dir = await _folder;
    if (!dir.existsSync()) return [];
    final out = <SavedTalk>[];
    for (final f in dir.listSync().whereType<File>()) {
      if (!f.path.endsWith('.json') || f.path.endsWith('meta.json')) continue;
      try {
        out.add(SavedTalk.fromJson(jsonDecode(await f.readAsString()) as Map));
      } catch (e) {
        debugPrint('Talks: $e');
      }
    }
    return out..sort((a, b) => b.started.compareTo(a.started));
  }

  Future<SavedTalk?> latest() async => (await all()).firstOrNull;

  /// Saving and deleting, one at a time and in the order asked: two saves of
  /// one talk at once would take each other's file away.
  Future<void> _line = Future.value();
  Future<void> _inTurn(Future<void> Function() work) {
    final done = _line.then((_) => work());
    _line = done.catchError((_) {});
    return done;
  }

  Future<void> save(SavedTalk t) => _inTurn(() async {
    if (t.lines.isEmpty) return;
    final dir = await _folder;
    await dir.create(recursive: true);
    final f = File('${dir.path}/${t.id}.json');
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(jsonEncode(t.toJson()));
    await tmp.rename(f.path);
    notifyListeners();
  });

  Future<void> delete(String id) => _inTurn(() async {
    final f = File('${(await _folder).path}/$id.json');
    if (f.existsSync()) await f.delete();
    notifyListeners();
  });

  Future<void> deleteAll() => _inTurn(() async {
    final dir = await _folder;
    if (dir.existsSync()) await dir.delete(recursive: true);
    notifyListeners();
  });

  File _meta(Directory d) => File('${d.path}/meta.json');

  /// When a talk last pointed you to someone.
  Future<DateTime?> lastNudge() async {
    try {
      final j = jsonDecode(await _meta(await _folder).readAsString()) as Map;
      return DateTime.fromMillisecondsSinceEpoch(j['lastNudge'] as int);
    } catch (_) {
      return null;
    }
  }

  Future<void> nudged(DateTime at) async {
    final dir = await _folder;
    await dir.create(recursive: true);
    await _meta(dir).writeAsString(jsonEncode({'lastNudge': at.millisecondsSinceEpoch}));
  }
}
