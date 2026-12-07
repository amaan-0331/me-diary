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
    if (day != null) {
      final start = DateTime(year);
      final len = DateTime(year + 1).difference(start).inDays;
      return year + (DateTime(year, month!, day!).difference(start).inDays + .5) / len;
    }
    if (month != null) return year + (month! - .5) / 12;
    return year + switch (part) { YearPart.early => .2, YearPart.late => .8, _ => .5 };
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

/// How an entry felt. Optional, one per entry.
enum Mood {
  joyful('Joyful', Color(0xFFF0C75E)),
  calm('Calm', Color(0xFF6FD3B8)),
  grateful('Grateful', Color(0xFFB5D86A)),
  loved('Loved', Color(0xFFF28CA8)),
  tired('Tired', Color(0xFF9EA3C0)),
  low('Low', Color(0xFF7FB2F0)),
  anxious('Anxious', Color(0xFFC9A0F5)),
  angry('Frustrated', Color(0xFFF2766B));

  const Mood(this.label, this.color);

  final String label;
  final Color color;
}

/// The weather when an entry was written, from the weather widget.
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
    this.mood,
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
  Mood? mood;

  bool get isEmpty => text.trim().isEmpty && photos.isEmpty;

  /// The decimal year, for ordering and for Lines.
  double get t {
    final m = minute;
    if (m == null || date.day == null) return date.t;
    final d = date.date!.add(Duration(minutes: m));
    return yearOf(d);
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
        if (mood != null) 'mood': mood!.name,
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
        mood: Mood.values.asNameMap()[j['mood']],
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
    required this.color,
    required this.group,
    this.since,
    this.left,
    this.leftAt,
  });

  final String id;
  String name;
  Color color;
  PersonGroup group;

  /// When their line starts: when they were born (family) or when you met.
  FuzzyDate? since;

  /// How and when their line ends; both null while they're still here.
  Left? left;
  FuzzyDate? leftAt;

  bool get isYou => group == PersonGroup.you;

  /// "Born" for you and family, "Met" for everyone else.
  String get sinceWord => group == PersonGroup.you || group == PersonGroup.family ? 'Born' : 'Met';

  Person copy() => Person.fromJson(toJson());

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'color': color.toARGB32(),
        'group': group.name,
        if (since != null) 'since': since!.toJson(),
        if (left != null) 'left': left!.name,
        if (leftAt != null) 'leftAt': leftAt!.toJson(),
      };

  factory Person.fromJson(Map<String, Object?> j) => Person(
        id: j['id']! as String,
        name: j['name'] as String? ?? '',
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
