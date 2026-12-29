import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

import '../telemetry/telemetry.dart';
import 'model.dart';

/// Keeps the diary on the phone: one JSON file plus a photos folder, in
/// the app's private storage. Every change is saved a moment later; the
/// file is written to a temporary name first and then swapped in, so a
/// crash mid-write never loses what was there.
class DiaryStore extends ChangeNotifier {
  DiaryStore(this.dir, {this.saves = true});

  /// A copy of [of] that's never written anywhere: for showing a change
  /// before it's made.
  DiaryStore.draft(DiaryStore of)
      : dir = of.dir,
        saves = false {
    _read(of.toJson());
    _sortEntries();
    _loaded = true;
  }

  /// A diary that lives only in memory, with nobody but you: the welcome's
  /// made-up family.
  DiaryStore.memory()
      : dir = Directory.systemTemp,
        saves = false {
    _people.add(Person(id: 'you', name: 'You', color: youColor, group: PersonGroup.you));
    _loaded = true;
  }

  /// The diary's folder: `diary.json` and `photos/`.
  final Directory dir;

  /// False for a [DiaryStore.draft], and for the quick note's copy.
  final bool saves;

  /// The diary on disk. With [saves] false it's only read: the quick note
  /// uses one for its pickers and writes to the inbox instead.
  static Future<DiaryStore> open({bool saves = true}) async {
    final docs = await getApplicationDocumentsDirectory();
    final store = DiaryStore(Directory('${docs.path}/diary'), saves: saves);
    await store.load();
    return store;
  }

  static const _version = 1;
  static final _rand = math.Random();

  final List<Entry> _entries = [];
  final List<Person> _people = [];
  final List<Connection> _connections = [];
  final Map<String, Object?> settings = {};

  bool _loaded = false;
  bool get loaded => _loaded;

  /// Bumped on every change: lets backup know there's something new.
  int revision = 0;

  Timer? _saveTimer;
  Future<void>? _saving;

  File get _file => File('${dir.path}/diary.json');
  Directory get photosDir => Directory('${dir.path}/photos');

  /// Quick notes from the home screen wait here, a file each, until the
  /// diary takes them in (see quick_note.dart).
  Directory get inboxDir => Directory('${dir.path}/inbox');
  File photo(String name) => File('${photosDir.path}/$name');

  /// Newest first.
  List<Entry> get entries => List.unmodifiable(_entries);
  List<Person> get people => List.unmodifiable(_people);
  List<Connection> get connections => List.unmodifiable(_connections);

  Person get you => _people.firstWhere((p) => p.isYou);

  Person? person(String id) {
    for (final p in _people) {
      if (p.id == id) return p;
    }
    return null;
  }

  Entry? entry(String id) {
    for (final e in _entries) {
      if (e.id == id) return e;
    }
    return null;
  }

  static String newId() =>
      DateTime.now().microsecondsSinceEpoch.toRadixString(36) + _rand.nextInt(1 << 20).toRadixString(36).padLeft(4, '0');

  // Loading and saving --------------------------------------------------

  Future<void> load() async {
    _entries.clear();
    _people.clear();
    _connections.clear();
    settings.clear();
    Map<String, Object?>? json;
    final start = DateTime.now();
    var bytes = 0;
    var fromBackup = false;
    for (final f in [_file, File('${_file.path}.bak')]) {
      if (!f.existsSync()) continue;
      try {
        final text = await f.readAsString();
        bytes = text.length;
        json = jsonDecode(text) as Map<String, Object?>;
        fromBackup = f != _file;
        break;
      } catch (e, st) {
        debugPrint('Diary: could not read ${f.path}: $e');
        // Never the text: only that it couldn't be read, and which file.
        Telemetry.error(e, st, where: 'diary.read', tags: {'file': f == _file ? 'diary' : 'backup'});
      }
    }
    if (json != null) _read(json);
    final inbox = _readInbox();
    if (!_people.any((p) => p.isYou)) {
      _people.insert(0, Person(id: 'you', name: 'You', color: youColor, group: PersonGroup.you));
    }
    _sortEntries();
    _loaded = true;
    notifyListeners();
    if (saves) {
      Telemetry.record(
        'Diary: open',
        'diary.load',
        start: start,
        tags: {if (fromBackup) 'from': 'backup'},
        bytes: {'size': bytes},
        counts: {'entries': _entries.length, 'people': _people.length, 'photos': _entries.fold<int>(0, (a, e) => a + e.photos.length)},
      );
    }
    if (inbox.isNotEmpty && saves) await _keep(inbox);
  }

  void _read(Map<String, Object?> json) {
    for (final e in (json['entries'] as List? ?? const [])) {
      _entries.add(Entry.fromJson((e as Map).cast()));
    }
    for (final p in (json['people'] as List? ?? const [])) {
      _people.add(Person.fromJson((p as Map).cast()));
    }
    for (final c in (json['connections'] as List? ?? const [])) {
      _connections.add(Connection.fromJson((c as Map).cast()));
    }
    settings.addAll((json['settings'] as Map? ?? const {}).cast());
  }

  Map<String, Object?> toJson() => {
        'v': _version,
        'entries': [for (final e in _entries) e.toJson()],
        'people': [for (final p in _people) p.toJson()],
        'connections': [for (final c in _connections) c.toJson()],
        'settings': settings,
      };

  /// Something changed: tell the screens now, write the file shortly.
  /// [content] is false for settings, which backups don't wait on.
  void changed({bool content = true}) {
    revision++;
    if (content) settings['lastChange'] = DateTime.now().millisecondsSinceEpoch;
    notifyListeners();
    if (!saves) return;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 400), flush);
  }

  /// Writes now if anything is waiting to be written.
  Future<void> flush() async {
    if (!saves) return;
    _saveTimer?.cancel();
    _saveTimer = null;
    while (_saving != null) {
      await _saving;
    }
    final done = _write();
    _saving = done;
    try {
      await done;
    } finally {
      _saving = null;
    }
  }

  Future<void> _write() async {
    final took = Stopwatch()..start();
    try {
      await dir.create(recursive: true);
      final text = jsonEncode(toJson());
      final tmp = File('${_file.path}.tmp');
      await tmp.writeAsString(text, flush: true);
      if (_file.existsSync()) await _file.copy('${_file.path}.bak');
      await tmp.rename(_file.path);
      Telemetry.timing('diary.save', took.elapsedMilliseconds);
    } catch (e, st) {
      Telemetry.error(e, st, where: 'diary.save');
      rethrow;
    }
  }

  // The quick note's inbox ---------------------------------------------

  /// Puts a quick note in the inbox: its entry, and anyone added for it.
  /// Written whole or not at all, like the diary.
  Future<void> putInInbox(Entry e, {List<Person> people = const []}) async {
    await inboxDir.create(recursive: true);
    final f = File('${inboxDir.path}/${e.id}.json');
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(jsonEncode({'entry': e.toJson(), 'people': [for (final p in people) p.toJson()]}), flush: true);
    await tmp.rename(f.path);
  }

  /// Takes a quick note back out of the inbox (it was emptied).
  void dropFromInbox(String entryId) {
    try {
      final f = File('${inboxDir.path}/$entryId.json');
      if (f.existsSync()) f.deleteSync();
    } catch (_) {}
  }

  /// Takes in quick notes saved while the diary was open. True if there
  /// were any.
  Future<bool> takeInbox() async {
    if (!_loaded || !saves) return false;
    final files = _readInbox();
    if (files.isEmpty) return false;
    _sortEntries();
    await _keep(files);
    return true;
  }

  /// Reads the inbox into the diary in memory: each note's entry (replacing
  /// an earlier save of the same note) and the people it added. Returns the
  /// files read.
  List<File> _readInbox() {
    final List<FileSystemEntity> list;
    try {
      if (!inboxDir.existsSync()) return const [];
      list = inboxDir.listSync();
    } catch (_) {
      return const [];
    }
    final read = <File>[];
    for (final f in list.whereType<File>()) {
      if (!f.path.endsWith('.json')) continue;
      try {
        final j = (jsonDecode(f.readAsStringSync()) as Map).cast<String, Object?>();
        for (final p in (j['people'] as List? ?? const [])) {
          final person = Person.fromJson((p as Map).cast());
          if (this.person(person.id) == null) _people.add(person);
        }
        final e = Entry.fromJson((j['entry']! as Map).cast());
        _entries.removeWhere((x) => x.id == e.id);
        _entries.add(e);
        read.add(f);
      } catch (e) {
        debugPrint('Diary: could not read quick note ${f.path}: $e');
      }
    }
    return read;
  }

  /// Writes the diary with the inbox's notes in it, then empties the inbox.
  Future<void> _keep(List<File> inbox) async {
    changed();
    await flush();
    for (final f in inbox) {
      try {
        f.deleteSync();
      } catch (_) {}
    }
  }

  /// Replaces the whole diary with [json] (from a backup).
  Future<void> replaceWith(Map<String, Object?> json) async {
    _entries.clear();
    _people.clear();
    _connections.clear();
    settings.clear();
    _read(json);
    if (!_people.any((p) => p.isYou)) {
      _people.insert(0, Person(id: 'you', name: 'You', color: youColor, group: PersonGroup.you));
    }
    _sortEntries();
    changed();
    await flush();
  }

  /// Remembers a setting nothing on screen shows: saved, without a rebuild.
  void note(String key, Object value) {
    settings[key] = value;
    if (!saves) return;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 400), flush);
  }

  void setSetting(String key, Object? value) {
    if (value == null) {
      settings.remove(key);
    } else {
      settings[key] = value;
    }
    changed(content: false);
  }

  // Entries -------------------------------------------------------------

  void _sortEntries() {
    final at = Map<Entry, double>.identity();
    for (final e in _entries) {
      at[e] = e.t;
    }
    _entries.sort((a, b) {
      final c = at[b]!.compareTo(at[a]!);
      return c != 0 ? c : b.written.compareTo(a.written);
    });
  }

  /// Adds the entry, or saves changes to it.
  void putEntry(Entry e) {
    e.edited = DateTime.now();
    final i = _entries.indexWhere((x) => x.id == e.id);
    if (i < 0) {
      _entries.add(e);
    } else {
      _entries[i] = e;
    }
    _sortEntries();
    changed();
  }

  void deleteEntry(String id) {
    final e = entry(id);
    if (e == null) return;
    _entries.remove(e);
    for (final name in e.photos) {
      _deletePhoto(name);
    }
    changed();
  }

  /// Copies a picked photo into the diary and returns its name.
  Future<String> addPhoto(File source) async {
    await photosDir.create(recursive: true);
    final dot = source.path.lastIndexOf('.');
    final ext = dot > 0 && source.path.length - dot <= 5 ? source.path.substring(dot).toLowerCase() : '.jpg';
    final name = '${newId()}$ext';
    await source.copy(photo(name).path);
    return name;
  }

  /// Removes photo files no entry uses any more (say, added to a draft
  /// that was then thrown away).
  void dropPhotos(Iterable<String> names) {
    final used = {for (final e in _entries) ...e.photos};
    for (final n in names) {
      if (!used.contains(n)) _deletePhoto(n);
    }
  }

  void _deletePhoto(String name) {
    try {
      final f = photo(name);
      if (f.existsSync()) f.deleteSync();
    } catch (_) {}
  }

  // People and connections ---------------------------------------------

  Person addPerson(String name, {PersonGroup group = PersonGroup.friend, Color? color, FuzzyDate? since}) {
    final p = Person(id: newId(), name: name.trim(), color: color ?? nextColor(), group: group, since: since);
    _people.add(p);
    changed();
    return p;
  }

  void putPerson(Person p) {
    final i = _people.indexWhere((x) => x.id == p.id);
    if (i < 0) {
      _people.add(p);
    } else {
      _people[i] = p;
    }
    changed();
  }

  void deletePerson(String id) {
    final p = person(id);
    if (p == null || p.isYou) return;
    _people.remove(p);
    _connections.removeWhere((c) => c.involves(id));
    for (final e in _entries) {
      e.people.remove(id);
    }
    changed();
  }

  /// The colour fewest people have, and not one of the last few people
  /// added, so neighbours on Lines don't come out the same colour.
  Color nextColor() {
    final counts = {for (final c in personColors) c.$1.toARGB32(): 0};
    for (final p in _people) {
      final k = p.color.toARGB32();
      if (counts.containsKey(k)) counts[k] = counts[k]! + 1;
    }
    final recent = {for (final p in _people.reversed.take(4)) p.color.toARGB32()};
    final least = counts.values.reduce(math.min);
    final tied = [for (final e in counts.entries) if (e.value == least) e.key];
    return Color(tied.firstWhere((k) => !recent.contains(k), orElse: () => tied.first));
  }

  Connection connect(String a, String b, Kind kind, {String? label, FuzzyDate? since, FuzzyDate? until}) {
    final c = Connection(id: newId(), a: a, b: b, kind: kind, label: label, since: since, until: until);
    _connections.add(c);
    changed();
    return c;
  }

  void putConnection(Connection c) {
    final i = _connections.indexWhere((x) => x.id == c.id);
    if (i >= 0) _connections[i] = c;
    changed();
  }

  void disconnect(String id) {
    _connections.removeWhere((c) => c.id == id);
    changed();
  }

  List<Connection> connectionsOf(String id) => [for (final c in _connections) if (c.involves(id)) c];

  List<String> parentsOf(String id) => [for (final c in _connections) if (c.kind == Kind.parent && c.b == id) c.a];
  List<String> childrenOf(String id) => [for (final c in _connections) if (c.kind == Kind.parent && c.a == id) c.b];
  List<String> partnersOf(String id) => [for (final c in _connections) if (c.kind == Kind.partner && c.involves(id)) c.other(id)];
  List<String> siblingsOf(String id) {
    final out = <String>{
      for (final c in _connections)
        if (c.kind == Kind.sibling && c.involves(id)) c.other(id),
      for (final p in parentsOf(id)) ...childrenOf(p),
    }..remove(id);
    return out.toList();
  }

  /// What someone is to you, worked out from the connections: "Your
  /// parent", "Your grandparent", "Your sister"… or null when they aren't
  /// linked to you.
  String? relationToYou(String id) {
    final me = you.id;
    if (id == me) return null;
    final direct = [for (final c in _connections) if (c.involves(id) && c.involves(me)) c];
    for (final c in direct) {
      switch (c.kind) {
        case Kind.partner:
          return c.until != null || person(id)?.left == Left.drifted ? 'Your former partner' : 'Your partner';
        case Kind.parent:
          return c.a == id ? 'Your parent' : 'Your child';
        case Kind.sibling:
          return 'Your sibling';
        case Kind.friend:
          return 'Friend';
        case Kind.other:
          return c.label?.isNotEmpty == true ? _cap(c.label!) : null;
      }
    }
    final parents = parentsOf(me);
    final grand = {for (final p in parents) ...parentsOf(p)};
    if (grand.contains(id) || grand.any((g) => partnersOf(g).contains(id))) return 'Your grandparent';
    if (siblingsOf(me).contains(id)) return 'Your sibling';
    if (parents.any((p) => partnersOf(p).contains(id))) return 'Your parent’s partner';
    if (parents.any((p) => siblingsOf(p).contains(id))) return 'Your aunt or uncle';
    final kids = childrenOf(me);
    if (kids.any((k) => childrenOf(k).contains(id))) return 'Your grandchild';
    if (partnersOf(me).any((p) => parentsOf(p).contains(id))) return 'Your partner’s parent';
    if (siblingsOf(me).any((s) => childrenOf(s).contains(id))) return 'Your niece or nephew';
    return null;
  }

  /// When someone came into your life, if a connection with you says so:
  /// the earliest dated partner, friend or other link. Null for parents,
  /// siblings and children, whose line's own start says it.
  FuzzyDate? metYou(String id) {
    final me = you.id;
    if (id == me) return null;
    FuzzyDate? first;
    for (final c in _connections) {
      if (c.kind == Kind.parent || c.kind == Kind.sibling) continue;
      if (!c.involves(id) || !c.involves(me) || c.since == null) continue;
      if (first == null || c.since!.t < first.t) first = c.since;
    }
    return first;
  }

  static String _cap(String s) => s[0].toUpperCase() + s.substring(1);

  /// A short line for lists: what they are to you, else their group.
  String describe(Person p) {
    if (p.isYou) {
      // Your partner now: not an ex, not someone who has gone; the latest
      // if there's more than one.
      final now = [
        for (final c in _connections)
          if (c.kind == Kind.partner && c.involves(p.id) && c.until == null)
            if (person(c.other(p.id)) case final o? when o.left == null) (c, o),
      ]..sort((x, y) => (x.$1.since?.t ?? 0).compareTo(y.$1.since?.t ?? 0));
      if (now.isNotEmpty) {
        final (c, o) = now.last;
        return 'With ${o.called}${c.since != null ? ' since ${c.since!.year}' : ''}';
      }
      return 'That’s you';
    }
    final rel = relationToYou(p.id) ?? (p.group == PersonGroup.family ? 'Family' : p.group == PersonGroup.friend ? 'Friend' : 'Someone you know');
    return switch (p.left) {
      Left.drifted => '$rel · drifted apart',
      Left.passed => '$rel · passed away',
      null => rel,
    };
  }

  // Queries ------------------------------------------------------------

  List<Entry> entriesWith(String personId) => [for (final e in _entries) if (e.people.contains(personId)) e];

  /// Entries on this day and month in any year, newest first.
  List<Entry> onDay(int month, int day) => [for (final e in _entries) if (e.date.month == month && e.date.day == day) e];

  /// Entries on a date in an earlier year, "on this day", without those you
  /// asked not to be brought up.
  List<Entry> onThisDay(DateTime now) => [
        for (final e in _entries)
          if (e.date.month == now.month && e.date.day == now.day && e.date.year < now.year && comesUp(e)) e,
      ];

  // Not brought up -----------------------------------------------------

  static const _hushEntries = 'hushEntries', _hushPeople = 'hushPeople';

  /// Entries and people the diary never brings up by itself. They're still in
  /// it, to find and to read.
  List<Entry> get hushedEntries => [for (final id in _ids(_hushEntries)) ?entry(id)];
  List<Person> get hushedPeople => [for (final id in _ids(_hushPeople)) ?person(id)];
  List<String> _ids(String key) => [...(settings[key] as List? ?? const []).whereType<String>()];

  /// Whether the diary may bring [e] up by itself.
  bool comesUp(Entry e) => !_ids(_hushEntries).contains(e.id) && !_ids(_hushPeople).any(e.people.contains);

  void hushEntry(String id, bool on) => _hush(_hushEntries, id, on);
  void hushPerson(String id, bool on) => _hush(_hushPeople, id, on);
  void _hush(String key, String id, bool on) {
    final ids = _ids(key)..remove(id);
    if (on) ids.add(id);
    ids.isEmpty ? settings.remove(key) : settings[key] = ids;
    // Worth a backup: it should hold on your next phone too.
    changed();
  }

  /// Days of [year]/[month] that have entries.
  Set<int> daysWritten(int year, int month) => {
        for (final e in _entries)
          if (e.date.year == year && e.date.month == month && e.date.day != null) e.date.day!,
      };

  List<Entry> inMonthOnly(int year, int month) =>
      [for (final e in _entries) if (e.date.year == year && e.date.month == month && e.date.day == null) e];

  /// Places used so far, most used first.
  List<String> places() {
    final counts = <String, int>{};
    for (final e in _entries) {
      final p = e.place;
      if (p != null && p.isNotEmpty) counts[p] = (counts[p] ?? 0) + 1;
    }
    return counts.keys.toList()..sort((a, b) => counts[b]!.compareTo(counts[a]!));
  }

  /// The feeling words used in entries, most used first.
  List<String> usedFeelingWords() {
    final counts = <String, int>{};
    for (final e in _entries) {
      for (final w in e.feeling?.words ?? const <String>[]) {
        counts[w] = (counts[w] ?? 0) + 1;
      }
    }
    return counts.keys.toList()..sort((a, b) => counts[b]!.compareTo(counts[a]!));
  }

  /// Finds entries by words, people's names, places and feelings. [corner]
  /// is where on the feeling field; [feeling] one of its words.
  List<Entry> search({String query = '', String? person, String? place, Corner? corner, String? feeling, bool photos = false}) {
    final words = query.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    final byId = {for (final p in _people) p.id: p};
    return [
      for (final e in _entries)
        if ((person == null || e.people.contains(person)) &&
            (place == null || e.place == place) &&
            (corner == null || e.feeling?.corner == corner) &&
            (feeling == null || (e.feeling?.words.contains(feeling) ?? false)) &&
            (!photos || e.photos.isNotEmpty) &&
            words.every((w) {
              if (e.text.toLowerCase().contains(w)) return true;
              if ((e.place ?? '').toLowerCase().contains(w)) return true;
              if (e.feeling?.words.any((f) => f.toLowerCase().contains(w)) ?? false) return true;
              if (e.date.label.toLowerCase().contains(w)) return true;
              return e.people.any((id) => byId[id]?.matches(w) ?? false);
            }))
          e,
    ];
  }
}

/// Puts the [DiaryStore] and [DiaryNav] above the app. The store is opened
/// the first time something asks for it.
class DiaryScope extends StatefulWidget {
  const DiaryScope({super.key, required this.child, this.store});

  final Widget child;

  /// For tests: a store to use instead of the one on disk.
  final DiaryStore? store;

  static DiaryStore? maybeStore(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_DiaryInherited>()?.notifier;

  /// The store, rebuilding [context] when the diary changes.
  static DiaryStore of(BuildContext context) => maybeStore(context)!;

  /// The store, without listening.
  static DiaryStore read(BuildContext context) =>
      (context.getElementForInheritedWidgetOfExactType<_DiaryInherited>()!.widget as _DiaryInherited).notifier!;

  static DiaryNav nav(BuildContext context) => context.findAncestorStateOfType<_DiaryScopeState>()!.nav;

  /// Opens the diary from disk if it isn't open yet.
  static Future<void> ensureOpen(BuildContext context) => context.findAncestorStateOfType<_DiaryScopeState>()!.ensureOpen();

  @override
  State<DiaryScope> createState() => _DiaryScopeState();
}

class _DiaryScopeState extends State<DiaryScope> with WidgetsBindingObserver {
  DiaryStore? _store;
  Future<void>? _opening;
  final nav = DiaryNav();

  /// The quick note asks here whether the app can take its note in
  /// (QuickNoteActivity's "handOff").
  static const _channel = MethodChannel('me/diary');

  @override
  void initState() {
    super.initState();
    _store = widget.store;
    WidgetsBinding.instance.addObserver(this);
    if (widget.store == null) _channel.setMethodCallHandler(_handle);
  }

  /// True if the diary is open here and took the note in; false and the
  /// quick note takes it in itself, as nothing here holds the diary.
  Future<Object?> _handle(MethodCall call) async {
    if (call.method != 'inbox') return null;
    final s = _store;
    if (s == null || !s.loaded) return false;
    await s.takeInbox();
    return true;
  }

  Future<void> ensureOpen() => _store != null
      ? Future.value()
      : _opening ??= DiaryStore.open().then((s) {
          if (mounted) setState(() => _store = s);
        });

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) _store?.flush();
    // A quick note left half-written (Me was closed before it was handed over).
    if (state == AppLifecycleState.resumed) _store?.takeInbox();
  }

  @override
  void dispose() {
    if (widget.store == null) _channel.setMethodCallHandler(null);
    WidgetsBinding.instance.removeObserver(this);
    nav.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _DiaryInherited(notifier: _store, child: widget.child);
}

class _DiaryInherited extends InheritedNotifier<DiaryStore> {
  const _DiaryInherited({required super.notifier, required super.child});
}

/// Moves between the diary's tabs from anywhere: "see it in Lines", "see
/// all memories with Nana".
class DiaryNav extends ChangeNotifier {
  int tab = 0;

  /// For Lines: the moment to move to, and the memory there (a day can have
  /// several).
  double? linesAt;
  String? linesOf;

  /// For Browse: a person to filter by, or a search to focus.
  String? browsePerson;
  bool focusSearch = false;

  void go(int tab, {double? linesAt, String? linesOf, String? browsePerson, bool focusSearch = false}) {
    this.tab = tab;
    this.linesAt = linesAt;
    this.linesOf = linesOf;
    this.browsePerson = browsePerson;
    this.focusSearch = focusSearch;
    notifyListeners();
  }
}
