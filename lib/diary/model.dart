import 'dart:ui' show Color;

/// The diary's data: entries, the people in your life, and how they're
/// connected. Plain classes with JSON in and out; [DiaryStore] keeps them.

const _months = [
  'January', 'February', 'March', 'April', 'May', 'June', //
  'July', 'August', 'September', 'October', 'November', 'December',
];
const _days = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

String monthName(int m) => _months[m - 1];
String weekdayName(DateTime d) => _days[d.weekday - 1];

/// The decimal year of a moment: 2014.5 is about the start of July 2014.
double yearOf(DateTime d) {
  final start = DateTime(d.year);
  final days = DateTime(d.year + 1).difference(start).inMinutes;
  return d.year + d.difference(start).inMinutes / days;
}

/// Part of a year, for a memory you can only place roughly.
enum YearPart { early, middle, late }

/// How sure a date is.
enum DatePrecision { day, month, year, around }

/// A date as precise as you know it: a day, a month, a year (perhaps early,
/// mid or late in it), or only "around" a year. Close enough is fine.
class FuzzyDate implements Comparable<FuzzyDate> {
  const FuzzyDate.day(this.year, int this.month, int this.day)
      : part = null,
        around = false;
  const FuzzyDate.month(this.year, int this.month)
      : day = null,
        part = null,
        around = false;
  const FuzzyDate.year(this.year, [this.part])
      : month = null,
        day = null,
        around = false;
  const FuzzyDate.around(this.year)
      : month = null,
        day = null,
        part = null,
        around = true;

  factory FuzzyDate.of(DateTime d) => FuzzyDate.day(d.year, d.month, d.day);

  final int year;
  final int? month;
  final int? day;
  final YearPart? part;
  final bool around;

  DatePrecision get precision => day != null
      ? DatePrecision.day
      : month != null
          ? DatePrecision.month
          : around
              ? DatePrecision.around
              : DatePrecision.year;

  /// The day itself, when the date is that precise.
  DateTime? get date => day == null ? null : DateTime(year, month!, day!);

  /// Where this sits on a timeline, as a decimal year (the middle of the
  /// span it stands for).
  double get t {
    if (day != null) return at(720);
    if (month != null) return year + (month! - .5) / 12;
    return year + switch (part) { YearPart.early => .2, YearPart.late => .8, _ => .5 };
  }

  /// The same for a [minute] of its day. In UTC, which has no clock changes
  /// to work out: a long diary asks this tens of thousands of times.
  double at(int minute) {
    final start = DateTime.utc(year), len = DateTime.utc(year + 1).difference(start).inDays;
    return year + (DateTime.utc(year, month!, day!).difference(start).inDays + minute / 1440) / len;
  }

  /// "14 June 2014", "June 2014", "Mid 2014", "2014", "Around 2014".
  String get label => switch (precision) {
        DatePrecision.day => '$day ${monthName(month!)} $year',
        DatePrecision.month => '${monthName(month!)} $year',
        DatePrecision.around => 'Around $year',
        DatePrecision.year => switch (part) {
            YearPart.early => 'Early $year',
            YearPart.middle => 'Mid $year',
            YearPart.late => 'Late $year',
            null => '$year',
          },
      };

  bool sameDay(DateTime d) => day == d.day && month == d.month && year == d.year;

  @override
  int compareTo(FuzzyDate other) => t.compareTo(other.t);

  @override
  bool operator ==(Object other) =>
      other is FuzzyDate && other.year == year && other.month == month && other.day == day && other.part == part && other.around == around;

  @override
  int get hashCode => Object.hash(year, month, day, part, around);

  @override
  String toString() => label;

  Map<String, Object?> toJson() => {
        'y': year,
        if (month != null) 'm': month,
        if (day != null) 'd': day,
        if (part != null) 'p': part!.name,
        if (around) 'a': true,
      };

  static FuzzyDate? fromJson(Object? json) {
    if (json is! Map) return null;
    final y = json['y'] as int;
    final m = json['m'] as int?, d = json['d'] as int?;
    if (d != null && m != null) return FuzzyDate.day(y, m, d);
    if (m != null) return FuzzyDate.month(y, m);
    if (json['a'] == true) return FuzzyDate.around(y);
    final p = json['p'] as String?;
    return FuzzyDate.year(y, p == null ? null : YearPart.values.byName(p));
  }
}

/// The four corners of the feeling field.
enum Corner {
  tense('Tense', Color(0xFFF2766B), -.6, .6),
  bright('Bright', Color(0xFFF0C75E), .6, .6),
  low('Low', Color(0xFF7FB2F0), -.6, -.6),
  easy('At ease', Color(0xFF6FD3B8), .6, -.6);

  const Corner(this.label, this.color, this.x, this.y);

  final String label;
  final Color color;

  /// A spot well inside the corner, for drawing it.
  final double x, y;

  static Corner of(double x, double y) => y >= 0 ? (x < 0 ? tense : bright) : (x < 0 ? low : easy);
}

/// How an entry felt: a spot on the feeling field and up to three words.
///
/// [x] runs from heavy (-1) to light (1), [y] from less energy (-1) to more
/// (1). This is the Mood Meter: tired and calm both feel low on energy, but
/// one is heavy and the other light.
class Feeling {
  const Feeling(this.x, this.y, [this.words = const []]);

  /// A feeling put where its word sits on the field.
  factory Feeling.word(String word) {
    final (x, y) = feelingWords[word] ?? (0.0, 0.0);
    return Feeling(x, y, [word]);
  }

  static const maxWords = 3;

  final double x, y;
  final List<String> words;

  Corner get corner => Corner.of(x, y);
  Color get color => feelingColor(x, y);

  /// "Grateful, Nostalgic", or the corner when no words were picked.
  String get label => words.isEmpty ? corner.label : words.join(', ');

  Map<String, Object?> toJson() => {
        'x': (x * 1000).round() / 1000,
        'y': (y * 1000).round() / 1000,
        if (words.isNotEmpty) 'w': words,
      };

  /// Also reads the single mood word entries had before the feeling field.
  static Feeling? fromJson(Object? j) {
    if (j is Map && j['x'] is num && j['y'] is num) {
      return Feeling((j['x'] as num).toDouble(), (j['y'] as num).toDouble(), [...?(j['w'] as List?)?.cast<String>()]);
    }
    final word = _moods[j];
    return word == null ? null : Feeling.word(word);
  }

  static const _moods = {
    'joyful': 'Joyful',
    'calm': 'Calm',
    'grateful': 'Grateful',
    'loved': 'Loved',
    'tired': 'Tired',
    'low': 'Down',
    'anxious': 'Anxious',
    'angry': 'Frustrated',
  };
}

/// Words for feelings, each where it sits on the feeling field (x, y).
const feelingWords = <String, (double, double)>{
  // More energy, light.
  'Excited': (.7, .85),
  'Amazed': (.55, .95),
  'Joyful': (.85, .6),
  'Inspired': (.45, .75),
  'Proud': (.6, .5),
  'Motivated': (.3, .6),
  'Playful': (.75, .35),
  'In love': (.92, .45),
  'Hopeful': (.4, .25),
  'Curious': (.2, .4),
  // Less energy, light.
  'Loved': (.9, -.15),
  'Grateful': (.8, -.25),
  'Content': (.65, -.35),
  'Relieved': (.4, -.3),
  'Tender': (.75, -.55),
  'Calm': (.5, -.6),
  'Cosy': (.65, -.75),
  'Safe': (.3, -.65),
  'Peaceful': (.45, -.88),
  'Nostalgic': (.12, -.4),
  // More energy, heavy.
  'Overwhelmed': (-.5, .9),
  'Angry': (-.85, .8),
  'Anxious': (-.6, .7),
  'Nervous': (-.3, .75),
  'Stressed': (-.5, .55),
  'Frustrated': (-.75, .45),
  'Restless': (-.2, .5),
  'Irritated': (-.4, .3),
  'Jealous': (-.65, .25),
  'Embarrassed': (-.3, .2),
  // Less energy, heavy.
  'Guilty': (-.5, -.15),
  'Disappointed': (-.65, -.25),
  'Hurt': (-.85, -.3),
  'Sad': (-.75, -.5),
  'Down': (-.5, -.45),
  'Homesick': (-.3, -.4),
  'Lonely': (-.65, -.65),
  'Bored': (-.12, -.55),
  'Tired': (-.25, -.8),
  'Drained': (-.5, -.85),
  'Empty': (-.75, -.92),
};

/// The colour of a spot on the feeling field, blended from its corners.
Color feelingColor(double x, double y) {
  final u = ((x + 1) / 2).clamp(0.0, 1.0), v = ((y + 1) / 2).clamp(0.0, 1.0);
  final top = Color.lerp(Corner.tense.color, Corner.bright.color, u)!;
  final bottom = Color.lerp(Corner.low.color, Corner.easy.color, u)!;
  return Color.lerp(bottom, top, v)!;
}

/// The words closest to a spot, nearest first.
List<String> wordsNear(double x, double y, {int count = 8}) {
  double d((double, double) p) => (p.$1 - x) * (p.$1 - x) + (p.$2 - y) * (p.$2 - y);
  return (feelingWords.keys.toList()..sort((a, b) => d(feelingWords[a]!).compareTo(d(feelingWords[b]!)))).take(count).toList();
}

/// The weather when an entry was written, from Open-Meteo (here.dart).
class EntryWeather {
  const EntryWeather({required this.tempC, required this.condition});

  final double tempC;

  /// clear, partly, cloudy, rain, storm, snow or fog.
  final String condition;

  String label({bool fahrenheit = false}) {
    final v = fahrenheit ? tempC * 9 / 5 + 32 : tempC;
    return '${v.round()}° · ${conditionName(condition)}';
  }

  static String conditionName(String c) => switch (c) {
        'clear' => 'Clear',
        'partly' => 'Partly cloudy',
        'cloudy' => 'Cloudy',
        'rain' => 'Rain',
        'storm' => 'Storm',
        'snow' => 'Snow',
        'fog' => 'Fog',
        _ => c,
      };

  Map<String, Object?> toJson() => {'c': tempC, 'w': condition};

  static EntryWeather? fromJson(Object? json) =>
      json is Map ? EntryWeather(tempC: (json['c'] as num).toDouble(), condition: json['w'] as String) : null;
}

/// What stands in the valley for a day that mattered, so you can find it
/// again from far away.
enum Big {
  tree('A tree'),
  arch('An arch'),
  house('A house'),
  tower('A tower'),
  pond('A pond');

  const Big(this.label);

  final String label;
}

class Entry {
  Entry({
    required this.id,
    required this.date,
    this.minute,
    required this.written,
    DateTime? edited,
    this.text = '',
    List<String>? people,
    List<String>? photos,
    this.place,
    this.weather,
    this.feeling,
    this.big,
  })  : edited = edited ?? written,
        people = people ?? [],
        photos = photos ?? [];

  final String id;
  FuzzyDate date;

  /// Minutes after midnight, for entries written on the day itself.
  int? minute;

  /// When the entry was first written, and last changed.
  final DateTime written;
  DateTime edited;

  String text;
  List<String> people;

  /// File names in the diary's photos folder.
  List<String> photos;
  String? place;
  EntryWeather? weather;
  Feeling? feeling;

  /// Set when this was a big day.
  Big? big;

  /// Its first few words, to name a big day by.
  String get short {
    final first = text.trim().split(RegExp(r'[.!?\n]')).first.trim();
    if (first.length <= 26) return first;
    final cut = first.lastIndexOf(' ', 26);
    return '${first.substring(0, cut < 8 ? 26 : cut)}…';
  }

  bool get isEmpty => text.trim().isEmpty && photos.isEmpty;

  /// The decimal year, for ordering and for Lines.
  double get t {
    final m = minute;
    return m == null || date.day == null ? date.t : date.at(m);
  }

  /// A moment for sorting entries on the same day: their time, else when
  /// they were written.
  DateTime get sortKey {
    final d = date.date;
    if (d == null) return DateTime(date.year).add(Duration(minutes: ((date.t - date.year) * 525600).round()));
    return d.add(Duration(minutes: minute ?? 0));
  }

  Entry copy() => Entry.fromJson(toJson());

  Map<String, Object?> toJson() => {
        'id': id,
        'date': date.toJson(),
        if (minute != null) 'min': minute,
        'written': written.millisecondsSinceEpoch,
        'edited': edited.millisecondsSinceEpoch,
        'text': text,
        if (people.isNotEmpty) 'people': people,
        if (photos.isNotEmpty) 'photos': photos,
        if (place != null) 'place': place,
        if (weather != null) 'weather': weather!.toJson(),
        if (feeling != null) 'feel': feeling!.toJson(),
        if (big != null) 'big': big!.name,
      };

  factory Entry.fromJson(Map<String, Object?> j) => Entry(
        id: j['id']! as String,
        date: FuzzyDate.fromJson(j['date'])!,
        minute: j['min'] as int?,
        written: DateTime.fromMillisecondsSinceEpoch(j['written']! as int),
        edited: DateTime.fromMillisecondsSinceEpoch((j['edited'] ?? j['written'])! as int),
        text: j['text'] as String? ?? '',
        people: [...?(j['people'] as List?)?.cast<String>()],
        photos: [...?(j['photos'] as List?)?.cast<String>()],
        place: j['place'] as String?,
        weather: EntryWeather.fromJson(j['weather']),
        feeling: Feeling.fromJson(j['feel'] ?? j['mood']),
        big: Big.values.asNameMap()[j['big']],
      );
}

enum PersonGroup {
  you('You'),
  family('Family'),
  friend('Friends'),
  other('Others');

  const PersonGroup(this.title);

  final String title;
}

/// How someone left your life, when they have.
enum Left {
  drifted('Drifted apart'),
  passed('Passed away');

  const Left(this.label);

  final String label;
}

class Person {
  Person({
    required this.id,
    required this.name,
    this.nickname,
    required this.color,
    required this.group,
    this.since,
    this.left,
    this.leftAt,
  });

  final String id;

  /// Their proper name: "Zainab".
  String name;

  /// What you call them, when it isn't their name: "Zaiii". Null when
  /// there isn't one.
  String? nickname;

  Color color;
  PersonGroup group;

  /// When their line starts: when they were born (family) or when you met.
  FuzzyDate? since;

  /// How and when their line ends; both null while they're still here.
  Left? left;
  FuzzyDate? leftAt;

  bool get isYou => group == PersonGroup.you;

  /// What you call them: their nickname, else their name. For anything
  /// that speaks of them the way you would: tags, their line, sentences.
  String get called => nickname ?? name;

  /// Sets the nickname, dropping one that's empty or just their name.
  void setNickname(String? v) {
    final t = v?.trim() ?? '';
    nickname = t.isEmpty || t.toLowerCase() == name.trim().toLowerCase() ? null : t;
  }

  /// Whether a search for [q] (lowercase) finds them by either name.
  bool matches(String q) => name.toLowerCase().contains(q) || (nickname?.toLowerCase().contains(q) ?? false);

  /// Whether [q] (lowercase) is exactly one of their names.
  bool isNamed(String q) => name.toLowerCase() == q || nickname?.toLowerCase() == q;

  /// "Born" for you and family, "Met" for everyone else.
  String get sinceWord => group == PersonGroup.you || group == PersonGroup.family ? 'Born' : 'Met';

  Person copy() => Person.fromJson(toJson());

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        if (nickname != null) 'nickname': nickname,
        'color': color.toARGB32(),
        'group': group.name,
        if (since != null) 'since': since!.toJson(),
        if (left != null) 'left': left!.name,
        if (leftAt != null) 'leftAt': leftAt!.toJson(),
      };

  factory Person.fromJson(Map<String, Object?> j) => Person(
        id: j['id']! as String,
        name: j['name'] as String? ?? '',
        nickname: j['nickname'] as String?,
        color: Color(j['color']! as int),
        group: PersonGroup.values.asNameMap()[j['group']] ?? PersonGroup.other,
        since: FuzzyDate.fromJson(j['since']),
        left: Left.values.asNameMap()[j['left']],
        leftAt: FuzzyDate.fromJson(j['leftAt']),
      );
}

/// How two people are connected. For [parent], [Connection.a] is the parent
/// of [Connection.b]; the other kinds go both ways.
enum Kind {
  partner('Partner'),
  parent('Parent'),
  sibling('Sibling'),
  friend('Friend'),
  other('Something else');

  const Kind(this.label);

  final String label;
}

class Connection {
  Connection({required this.id, required this.a, required this.b, required this.kind, this.label, this.since, this.until});

  final String id;
  final String a;
  final String b;
  final Kind kind;

  /// Your own word for it, for [Kind.other].
  String? label;
  FuzzyDate? since;
  FuzzyDate? until;

  bool involves(String id) => a == id || b == id;
  String other(String id) => a == id ? b : a;

  Map<String, Object?> toJson() => {
        'id': id,
        'a': a,
        'b': b,
        'kind': kind.name,
        if (label != null) 'label': label,
        if (since != null) 'since': since!.toJson(),
        if (until != null) 'until': until!.toJson(),
      };

  factory Connection.fromJson(Map<String, Object?> j) => Connection(
        id: j['id']! as String,
        a: j['a']! as String,
        b: j['b']! as String,
        kind: Kind.values.asNameMap()[j['kind']] ?? Kind.other,
        label: j['label'] as String?,
        since: FuzzyDate.fromJson(j['since']),
        until: FuzzyDate.fromJson(j['until']),
      );
}

/// Line colours to pick from. Amber is kept for you.
const personColors = <(Color, String)>[
  (Color(0xFFF28CA8), 'Pink'),
  (Color(0xFFF2766B), 'Coral'),
  (Color(0xFFF59E6B), 'Orange'),
  (Color(0xFFE8DCC2), 'Sand'),
  (Color(0xFFB5D86A), 'Lime'),
  (Color(0xFF6FD3B8), 'Teal'),
  (Color(0xFF6CCFF0), 'Sky'),
  (Color(0xFF7FB2F0), 'Blue'),
  (Color(0xFFC9A0F5), 'Violet'),
];

const youColor = Color(0xFFF0B46A);
