import 'model.dart';
import 'store.dart';

/// Suggestions while you write: who an entry is with and when it happened,
/// read from the words. Plain rules, no model; nothing is added until you
/// tap it.

// People -------------------------------------------------------------------

/// The people [text] mentions, in the order it mentions them: by name or
/// nickname ("Zara", "Nana's"), or by what they are to you ("my sister",
/// "Mum") when your connections say who that is.
List<String> peopleIn(DiaryStore s, String text) {
  final found = <(int, String)>[];
  for (final p in s.people) {
    if (p.isYou) continue;
    for (final n in _namesOf(p)) {
      final at = _nameAt(text, n);
      if (at != null) found.add((at, p.id));
    }
  }
  final named = [for (final f in found) f.$1];
  final lower = text.toLowerCase();
  for (final r in _relations) {
    final m = r.re.firstMatch(lower);
    if (m == null) continue;
    // "Dad" is whoever you call Dad, when someone is.
    if (named.any((at) => at >= m.start && at < m.end)) continue;
    final ids = [
      for (final id in r.who(s))
        if (s.person(id) case final p? when !p.isYou && !_otherSex(p, r.sex)) id,
    ];
    // "My cousin" with eight cousins says nothing about which one.
    if (ids.isEmpty || ids.length > 3) continue;
    for (final id in ids) {
      found.add((m.start, id));
    }
  }
  found.sort((a, b) => a.$1.compareTo(b.$1));
  return {for (final f in found) f.$2}.toList();
}

Iterable<String> _namesOf(Person p) sync* {
  final name = p.name.trim();
  yield name;
  if (p.nickname case final n?) yield n.trim();
  // "Zainab" finds Zainab Khan.
  final first = name.split(RegExp(r'\s+')).first;
  if (first != name) yield first;
}

/// Where [name] is in [text] as a whole word, or null. A name that's also
/// an everyday word ("Will", "Hope") only counts with a capital.
int? _nameAt(String text, String name) {
  if (name.length < 2) return null;
  final common = _commonWords.contains(name.toLowerCase());
  final re = RegExp('(?<![\\p{L}\\p{N}])${RegExp.escape(name)}(?![\\p{L}\\p{N}])', caseSensitive: false, unicode: true);
  for (final m in re.allMatches(text)) {
    final c = m.group(0)![0];
    if (!common || c != c.toLowerCase()) return m.start;
  }
  return null;
}

const _commonWords = {
  'will', 'may', 'june', 'april', 'august', 'grace', 'hope', 'joy', 'faith', 'rose', 'lily', 'daisy', 'ivy', //
  'amber', 'ruby', 'pearl', 'dawn', 'summer', 'autumn', 'winter', 'sky', 'rain', 'storm', 'sunny', 'mark',
  'bill', 'art', 'frank', 'jack', 'max', 'ray', 'rob', 'pat', 'sue', 'sandy', 'chase', 'hunter', 'gene', 'guy',
  'holly', 'iris', 'jade', 'rich', 'rocky', 'rusty', 'star', 'sage', 'river', 'honey', 'baby', 'angel', 'buddy',
  'bro', 'sis', 'love', 'noor', 'sunshine', 'precious', 'happy', 'lucky', 'early',
};

enum _Sex { f, m }

/// What someone's name says about them, when it's a word like "Mum".
_Sex? _sexOf(Person p) {
  for (final n in [p.name, ?p.nickname]) {
    final w = n.trim().toLowerCase();
    if (_female.contains(w)) return _Sex.f;
    if (_male.contains(w)) return _Sex.m;
  }
  return null;
}

/// Whether [p] is called something that rules them out: "Mum" doesn't
/// find the parent you call Dad.
bool _otherSex(Person p, _Sex? want) {
  if (want == null) return false;
  final has = _sexOf(p);
  return has != null && has != want;
}

const _female = {
  'mum', 'mom', 'mother', 'mama', 'mummy', 'mommy', 'ammi', 'amma', 'ammu', 'ummi', 'maa', 'grandma', //
  'grandmother', 'gran', 'granny', 'nan', 'nani', 'dadi', 'sister', 'sis', 'baji', 'apa', 'api', 'didi', 'wife',
  'daughter', 'aunt', 'auntie', 'aunty', 'khala', 'phuppo', 'phupho', 'phuppi', 'chachi', 'mumani', 'mami',
  'niece', 'granddaughter',
};
const _male = {
  'dad', 'father', 'papa', 'baba', 'abba', 'abbu', 'abbi', 'daddy', 'grandpa', 'grandfather', 'grandad', //
  'granddad', 'dada', 'bhai', 'bhaiya', 'brother', 'bro', 'husband', 'son', 'uncle', 'khalu', 'chacha', 'mamu',
  'mamoo', 'phuppa', 'nephew', 'grandson',
};

class _Relation {
  _Relation(String words, this.who, {this.sex, bool my = true})
    : re = RegExp(
        my ? r'\b(?:my|our)\s+(?:(?:' + _adjectives + r')\s+)?(?:' + words + r')s?(?![\p{L}-])' : r'(?<![\p{L}-])(?:' + words + r')(?![\p{L}-])',
        unicode: true,
      );

  final RegExp re;
  final List<String> Function(DiaryStore) who;
  final _Sex? sex;
}

/// Words that can sit between "my" and who: "my little sister".
const _adjectives = 'little|big|older|younger|elder|eldest|youngest|baby|kid|twin|late|dear|dearest|beloved|darling|sweet|lovely|amazing';

// Who's who, from your connections.
String _you(DiaryStore s) => s.you.id;
List<String> _parents(DiaryStore s) => s.parentsOf(_you(s));
List<String> _siblings(DiaryStore s) => s.siblingsOf(_you(s));
List<String> _children(DiaryStore s) => s.childrenOf(_you(s));
List<String> _grandparents(DiaryStore s) {
  final g = {for (final p in _parents(s)) ...s.parentsOf(p)};
  return {...g, for (final p in g) ...s.partnersOf(p)}.toList();
}

/// Your partner now: not an ex, not someone who's gone.
List<String> _partners(DiaryStore s) => [
  for (final c in s.connectionsOf(_you(s)))
    if (c.kind == Kind.partner && c.until == null)
      if (s.person(c.other(_you(s))) case final p? when p.left == null) p.id,
];
List<String> _auntsAndUncles(DiaryStore s) {
  final a = {for (final p in _parents(s)) ...s.siblingsOf(p)};
  return {...a, for (final p in a) ...s.partnersOf(p)}.toList();
}

List<String> _cousins(DiaryStore s) => {for (final a in _auntsAndUncles(s)) ...s.childrenOf(a)}.toList();
List<String> _niblings(DiaryStore s) => {for (final b in _siblings(s)) ...s.childrenOf(b)}.toList();
List<String> _grandchildren(DiaryStore s) => {for (final c in _children(s)) ...s.childrenOf(c)}.toList();
List<String> _inLaws(DiaryStore s) => {for (final p in _partners(s)) ...s.parentsOf(p)}.toList();
List<String> _siblingsInLaw(DiaryStore s) => {for (final p in _partners(s)) ...s.siblingsOf(p), for (final b in _siblings(s)) ...s.partnersOf(b)}.toList();

final _relations = [
  // What you call them, so no "my" needed: "Mum called".
  _Relation('mum|mom|mother|mama|mummy|mommy|ammi|amma|ammu|ummi|maa', _parents, sex: _Sex.f, my: false),
  _Relation('dad|father|papa|baba|abba|abbu|abbi|daddy', _parents, sex: _Sex.m, my: false),
  _Relation('grandma|grandmother|gran|granny|nan|nani|dadi', _grandparents, sex: _Sex.f, my: false),
  _Relation('grandpa|grandfather|grandad|granddad|dada', _grandparents, sex: _Sex.m, my: false),
  _Relation('nana', _grandparents, my: false),
  // What they are, which needs a "my": "her sister" isn't yours.
  _Relation('parent', _parents),
  _Relation('grandparent', _grandparents),
  _Relation('sister|sis|baji|apa|api|didi', _siblings, sex: _Sex.f),
  _Relation('brother|bro|bhai|bhaiya', _siblings, sex: _Sex.m),
  _Relation('sibling', _siblings),
  _Relation('wife|wifey|girlfriend|fianc[ée]e', _partners, sex: _Sex.f),
  _Relation('husband|hubby|boyfriend|fianc[ée]', _partners, sex: _Sex.m),
  _Relation('partner|spouse|other half', _partners),
  _Relation('daughter', _children, sex: _Sex.f),
  _Relation('son', _children, sex: _Sex.m),
  _Relation('kid|kids|children|child|little ones', _children),
  _Relation('aunt|auntie|aunty|khala|phuppo|phupho|phuppi|chachi|mumani|mami', _auntsAndUncles, sex: _Sex.f),
  _Relation('uncle|khalu|chacha|mamu|mamoo|phuppa', _auntsAndUncles, sex: _Sex.m),
  _Relation('cousin', _cousins),
  _Relation('niece', _niblings, sex: _Sex.f),
  _Relation('nephew', _niblings, sex: _Sex.m),
  _Relation('granddaughter', _grandchildren, sex: _Sex.f),
  _Relation('grandson', _grandchildren, sex: _Sex.m),
  _Relation('grandkid|grandchild|grandchildren', _grandchildren),
  _Relation('mother-in-law', _inLaws, sex: _Sex.f),
  _Relation('father-in-law', _inLaws, sex: _Sex.m),
  _Relation('in-law|in-laws', _inLaws),
  _Relation('sister-in-law', _siblingsInLaw, sex: _Sex.f),
  _Relation('brother-in-law', _siblingsInLaw, sex: _Sex.m),
];

// When ---------------------------------------------------------------------

/// A date the words point to, and the words that said it.
typedef DateHint = ({FuzzyDate date, String said});

/// When [text] says it happened, if it says: "yesterday", "on Sunday",
/// "last March", "summer of 2015", "when I was 12". The first one wins.
/// Never today or later; [born] is your own start, for ages.
DateHint? dateIn(String text, DateTime now, {FuzzyDate? born}) {
  final t = text.toLowerCase();
  final today = DateTime(now.year, now.month, now.day);
  DateTime ago(int days) => DateTime(today.year, today.month, today.day - days);
  final hits = <(int, int, FuzzyDate)>[];

  void rule(RegExp re, FuzzyDate? Function(RegExpMatch m) date) {
    for (final m in re.allMatches(t)) {
      final d = date(m);
      if (d == null) continue;
      if (d.year < 1900 || _notYet(d, today)) continue;
      hits.add((m.start, m.end, d));
      return;
    }
  }

  rule(RegExp(r'\bday before yesterday\b'), (_) => FuzzyDate.of(ago(2)));
  rule(RegExp(r'\b(?:yesterday|last night)\b'), (_) => FuzzyDate.of(ago(1)));
  rule(RegExp(r'\b(' + _count + r')\s+(day|week)s?\s+ago\b'), (m) => FuzzyDate.of(ago(_n(m[1]!) * (m[2] == 'week' ? 7 : 1))));
  rule(RegExp(r'(?<!\b(?:every|next|coming|this)\s)\b(last\s+|this past\s+|on\s+)?(' + _weekdays.join('|') + r')\b'), (m) {
    final wd = _weekdays.indexOf(m[2]!) + 1;
    var back = (today.weekday - wd) % 7;
    if (back == 0) {
      if (m[1]?.trim() != 'last') return null;
      back = 7;
    }
    return FuzzyDate.of(ago(back));
  });
  rule(RegExp(r'\blast month\b'), (_) => FuzzyDate.month(today.month == 1 ? today.year - 1 : today.year, today.month == 1 ? 12 : today.month - 1));
  rule(RegExp(r'\b(' + _count + r')\s+months?\s+ago\b'), (m) {
    final d = DateTime(today.year, today.month - _n(m[1]!));
    return FuzzyDate.month(d.year, d.month);
  });
  rule(RegExp(r'\blast year\b'), (_) => FuzzyDate.year(today.year - 1));
  rule(RegExp(r'\b(' + _count + r')\s+years?\s+ago\b'), (m) => FuzzyDate.around(today.year - _n(m[1]!)));
  // A month needs a year or an "in" to be a month: "I may go" isn't May.
  final months = _months.join('|');
  rule(RegExp(r'\b(' + months + r')\s+(?:of\s+)?((?:19|20)\d\d)\b'), (m) => FuzzyDate.month(int.parse(m[2]!), _month(m[1]!)));
  rule(RegExp(r'\b(in|last|during|this past)\s+(' + months + r')\b(?!\s+(?:of\s+)?(?:19|20)\d\d)'), (m) {
    final mo = _month(m[2]!);
    final last = m[1] != 'in' && m[1] != 'during';
    if (mo == today.month && !last) return null;
    return FuzzyDate.month(mo < today.month ? today.year : today.year - 1, mo);
  });
  rule(
    RegExp(
      r"(?<!\b(?:since|born|born in|from|until|till)\s)\b(?:(early|mid|late|the summer of|summer of|summer|around|back in|in|during)\s+)?((?:19|20)\d\d)(?![\d’'s])\b",
    ),
    (m) {
      final y = int.parse(m[2]!);
      if (y >= today.year) return null;
      return switch (m[1]) {
        'early' => FuzzyDate.year(y, YearPart.early),
        'mid' || 'the summer of' || 'summer of' || 'summer' => FuzzyDate.year(y, YearPart.middle),
        'late' => FuzzyDate.year(y, YearPart.late),
        'around' => FuzzyDate.around(y),
        _ => FuzzyDate.year(y),
      };
    },
  );
  if (born != null) {
    rule(RegExp(r'\bwhen (?:i|we) (?:was|were)\s+(?:about\s+|around\s+)?(\d{1,2}|' + _count + r')\b'), (m) => FuzzyDate.year(born.year + _n(m[1]!)));
  }

  if (hits.isEmpty) return null;
  // The first thing said; of two starting together, the longer.
  hits.sort((a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : b.$2.compareTo(a.$2));
  final h = hits.first;
  return (date: h.$3, said: text.substring(h.$1, h.$2));
}

/// Today or later: not something that happened.
bool _notYet(FuzzyDate d, DateTime today) => switch (d.precision) {
  DatePrecision.day => !d.date!.isBefore(today),
  DatePrecision.month => d.year > today.year || d.year == today.year && d.month! > today.month,
  _ => d.year > today.year,
};

const _weekdays = ['monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday', 'sunday'];
const _months = [
  'january', 'february', 'march', 'april', 'may', 'june', //
  'july', 'august', 'september', 'october', 'november', 'december',
];
int _month(String m) => _months.indexOf(m) + 1;

const _numbers = ['a', 'one', 'two', 'three', 'four', 'five', 'six', 'seven', 'eight', 'nine', 'ten', 'eleven', 'twelve'];
const _count = r'\d{1,2}|an?|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve';
int _n(String s) => int.tryParse(s) ?? (s == 'an' ? 1 : _numbers.indexOf(s).clamp(1, 12));
