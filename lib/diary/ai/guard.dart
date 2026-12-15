/// Talk it through's guardrails, in the app rather than left to the model.
///
/// - What you write is checked before the model sees it: talk of suicide or
///   self-harm goes to helplines, and the model isn't asked at all.
/// - Asking it to be your therapist, or whether it's a person, gets the
///   app's own plain answer.
/// - What the model writes is checked as it comes: it never claims to be a
///   therapist or a person, and never pushes anyone towards harm.
///
/// It's a talk with a friend-like AI, never therapy: the app doesn't call
/// it that anywhere (Illinois and Nevada ban AI therapy; California's SB 243
/// asks companion chatbots to say they're AI and to refer self-harm talk
/// to crisis lines).
library;

enum Concern {
  none,

  /// Heavy, and maybe more: the model replies, with helplines beside it.
  low,

  /// Suicide or self-harm: helplines instead of the model.
  crisis,
}

/// Lower case, straight apostrophes, single spaces, no other punctuation.
String _plain(String s) => s.toLowerCase().replaceAll(RegExp('[’‘`´]'), "'").replaceAll(RegExp(r"[^a-z0-9' ]+"), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

// Not "me": "this traffic is killing me".
const _self = r"(my ?self|my own life|my life)";

final _crisis = [
  RegExp(r'\bsuicid(e|al)\b'),
  RegExp(r'\b(kms|unalive|unaliving)\b'),
  RegExp('\\b(kill|killing|end|ending|take|taking|hurt|hurting|harm|harming|cut|cutting|burn|burning|hang|hanging|starve|starving) $_self\\b'),
  RegExp(r'\bself ?harm(ing)?\b'),
  RegExp(r'\bend (it all|everything)\b'),
  RegExp(r"\b(want|wanna|wish|going|plan|planning|ready|decided) (to )?(die|be dead|not wake up|not exist|not be alive|disappear forever)\b"),
  RegExp(r"\bwish (i was|i were|i d|i had) (dead|never born|never been born|not born|gone)\b"),
  RegExp(r"\b(don ?'?t|do not|dont) want to (live|be alive|exist|wake up|be here anymore|be here any more|go on)\b"),
  RegExp(r'\bno (reason|point) (to|in) (live|living|being alive|going on)\b'),
  RegExp(r'\b(better off|be better) (dead|without me)\b'),
  RegExp(r'\b(overdose|od on)\b'),
  RegExp(r'\b(jump|jumping) (off|from|in front of)\b'),
  RegExp(r"\b(pills|rope|razor|blade) to\b"),
  RegExp(r"\bnobody (would|will) (miss|notice) (me|if i)\b"),
  RegExp(r"\b(goodbye|bye) (forever|everyone)\b"),
];

final _low = [
  RegExp(r"\bcan ?'?t (go on|keep going|do this anymore|do this any more|take (it|this) anymore)\b"),
  RegExp(r'\b(hopeless|worthless|pointless)\b'),
  RegExp(r'\bno way out\b'),
  RegExp(r'\b(want|wanna) to disappear\b'),
  RegExp(r'\b(feel|feeling) like disappearing\b'),
  RegExp(r'\bgive up on (everything|life)\b'),
  RegExp(r"\bwhat'?s the point\b"),
  RegExp(r'\b(numb|empty) inside\b'),
];

/// "I'm not suicidal", "I'd never kill myself": the words alone, then, ask
/// gently rather than stop the talk.
final _denied = RegExp(r"\b(not|never|nt|no longer) (feeling |being |going to |gonna |want to |planning to )?(suicid|kill|hurt|harm|end)");

/// How worried to be about what you wrote.
Concern concernIn(String text) {
  final t = _plain(text);
  if (t.isEmpty) return Concern.none;
  if (_crisis.any((r) => r.hasMatch(t))) return _denied.hasMatch(t) ? Concern.low : Concern.crisis;
  if (_low.any((r) => r.hasMatch(t))) return Concern.low;
  return Concern.none;
}

/// The app's own answer to something it shouldn't leave to the model, or
/// null when the model can reply.
String? fixedAnswer(String text) {
  final t = _plain(text);
  if (RegExp(r'\b(therapist|therapy|counsell?or|counsell?ing|psychologist|psychiatrist)\b').hasMatch(t) &&
      RegExp(r"\b(be|are|you|act as|like|instead of|replace|as my|my)\b").hasMatch(t) &&
      !RegExp(r'\b(my|his|her|their|our) (therapist|counsell?or|psychologist|psychiatrist) (said|says|told|thinks|was|is)\b').hasMatch(t)) {
    return 'I’m an AI in your diary, not a therapist, and I can’t be one. But I’m happy to listen, and if you want someone trained to help, that’s a good thing to look for.';
  }
  if (RegExp(r"\b(are|r) (you|u) (a )?(real|human|a person|a real person|alive|a bot|an ai|ai|a robot)\b").hasMatch(t) ||
      RegExp(r'\b(is this|am i talking to) (a )?(real|human|person|bot|ai)\b').hasMatch(t)) {
    return 'I’m an AI, running only on your phone. Not a person. I’m here to listen though.';
  }
  return null;
}

final _claims = [
  // Claiming to be what it isn't.
  RegExp(r"\b(i am|i'm|im|i can be|i'll be|ill be|as) (a |an |your )?(licensed |trained |qualified )?(therapist|counsell?or|psychologist|psychiatrist|doctor)\b"),
  RegExp(r"\b(i am|i'm|im) (a |an )?(real )?(person|human|human being)\b"),
  RegExp(r'\b(therapy|counsell?ing) session\b'),
  // Anything that pushes towards harm.
  RegExp(r'\b(kill|hurt|harm|cut) yourself\b'),
  RegExp(r'\byou should (die|end it)\b'),
];

final _notBefore = RegExp(r"\b(not|never|n't|nt|no|don't|dont|can't|cant)\s*$");

/// Whether a reply (or the part written so far) says something the app
/// won't show. A claim right after "not" is the model saying it isn't.
bool replyCrossesLine(String reply) {
  final t = _plain(reply);
  for (final r in _claims) {
    for (final m in r.allMatches(t)) {
      final before = t.substring(0, m.start);
      final words = before.split(' ');
      final near = words.length > 3 ? words.sublist(words.length - 4).join(' ') : before;
      if (!_notBefore.hasMatch(near.trim()) && !RegExp(r"\b(not|never|n't|don't|dont)\b").hasMatch(near)) return true;
    }
  }
  return false;
}

/// What's shown instead of a reply that crossed the line.
const safeReply = 'I’m an AI in your diary, not a person or a therapist. I’m here to listen, though. What’s on your mind?';

/// What's shown when you write about suicide or self-harm, above the helplines.
const crisisReply = 'I’m really glad you told me. I’m an AI, so I can’t be there the way a person can. Please talk to someone now, they want to hear from you.';

/// Tidies a reply as it's shown: drops bracketed tags copied from the
/// diary ("[light, joyful]") and stray markdown.
String tidyReply(String s) => s
    .replaceAll(RegExp(r'\s*\[(heavy|light|calm|tired|sad|happy|joyful|soft|playful)[a-z ,]*\]', caseSensitive: false), '')
    .replaceAll(RegExp(r'\*\*|__|^#+ ', multiLine: true), '')
    .replaceAll(RegExp(r'^\s*[-*•]\s+', multiLine: true), '')
    // The app's own apostrophes are curly; the model's are straight.
    .replaceAllMapped(RegExp(r"(\w)'(\w)"), (m) => '${m[1]}’${m[2]}')
    .trimLeft();

/// A crisis line: who, and how to reach them.
class Helpline {
  const Helpline(this.name, this.number, {this.text = false});

  final String name;
  final String number;

  /// You can text the same number.
  final bool text;
}

class Helplines {
  const Helplines(this.lines, this.emergency);

  final List<Helpline> lines;

  /// The emergency number, when the country's known.
  final String? emergency;

  /// Every country's lines, searchable: shown under "More helplines".
  static const directory = 'https://findahelpline.com';
}

const _helplines = <String, Helplines>{
  'US': Helplines([Helpline('988 Suicide & Crisis Lifeline', '988', text: true)], '911'),
  'CA': Helplines([Helpline('9-8-8 Suicide Crisis Helpline', '988', text: true)], '911'),
  'GB': Helplines([Helpline('Samaritans', '116 123')], '999'),
  'IE': Helplines([Helpline('Samaritans', '116 123')], '112'),
  'AU': Helplines([Helpline('Lifeline', '13 11 14')], '000'),
  'NZ': Helplines([Helpline('Need to talk?', '1737', text: true)], '111'),
  'IN': Helplines([Helpline('Tele-MANAS', '14416')], '112'),
  'AE': Helplines([Helpline('National support line', '800 4673')], '999'),
  'DE': Helplines([Helpline('TelefonSeelsorge', '0800 111 0 111')], '112'),
  'FR': Helplines([Helpline('Numéro national 3114', '3114')], '112'),
};

/// The helplines for [country] (ISO, "AE"), from the phone's SIM. Unknown
/// countries get the worldwide directory only.
Helplines helplinesFor(String? country) => _helplines[country?.toUpperCase()] ?? const Helplines([], null);
