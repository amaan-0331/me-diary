import 'unicode_tables.dart';

/// The feelings model's tokenizer: BERT's uncased WordPiece, as e5-small's
/// tokenizer.json sets it up (BertNormalizer with lowercasing and accent
/// stripping, BertPreTokenizer, WordPiece with "##" pieces). It must give
/// the same ids as the Python `tokenizers` library, or the model reads
/// nonsense; test/diary/ai/wordpiece_test.dart checks it against ids from
/// there.
class WordPiece {
  WordPiece(List<String> vocab) : _ids = {for (var i = 0; i < vocab.length; i++) vocab[i]: i} {
    _unk = _ids['[UNK]']!;
    cls = _ids['[CLS]']!;
    sep = _ids['[SEP]']!;
  }

  /// A vocab.txt: one token per line, its line number its id.
  factory WordPiece.parse(String vocabTxt) {
    final lines = vocabTxt.split('\n');
    if (lines.isNotEmpty && lines.last.isEmpty) lines.removeLast();
    return WordPiece(lines);
  }

  final Map<String, int> _ids;
  late final int _unk;
  late final int cls, sep;

  static const _maxWord = 100;

  /// [text]'s ids, between [CLS] and [SEP].
  List<int> encode(String text) => [cls, ...pieces(text), sep];

  /// [text]'s ids without [CLS] and [SEP].
  List<int> pieces(String text) {
    final out = <int>[];
    for (final word in _words(_normalize(text))) {
      _wordPieces(word, out);
    }
    return out;
  }

  void _wordPieces(List<int> chars, List<int> out) {
    if (chars.length > _maxWord) {
      out.add(_unk);
      return;
    }
    final found = <int>[];
    var start = 0;
    while (start < chars.length) {
      var end = chars.length;
      int? id;
      while (start < end) {
        final piece = (start > 0 ? '##' : '') + String.fromCharCodes(chars, start, end);
        id = _ids[piece];
        if (id != null) break;
        end--;
      }
      if (id == null) {
        out.add(_unk);
        return;
      }
      found.add(id);
      start = end;
    }
    out.addAll(found);
  }

  /// Splits on spaces, and makes each punctuation mark a word of its own.
  static Iterable<List<int>> _words(List<int> chars) sync* {
    var word = <int>[];
    for (final c in chars) {
      if (c == 0x20) {
        if (word.isNotEmpty) yield word;
        word = [];
      } else if (_in(punctuationRanges, c)) {
        if (word.isNotEmpty) yield word;
        yield [c];
        word = [];
      } else {
        word.add(c);
      }
    }
    if (word.isNotEmpty) yield word;
  }

  /// BertNormalizer: control characters out, spaces as spaces, CJK
  /// characters spaced apart, accents stripped, lowercase.
  static List<int> _normalize(String text) {
    final out = <int>[];
    for (final c in text.runes) {
      if (c == 0 || c == 0xFFFD || _in(controlRanges, c)) continue;
      if (c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || _in(spaceRanges, c)) {
        out.add(0x20);
      } else if (_isCjk(c)) {
        out
          ..add(0x20)
          ..add(c)
          ..add(0x20);
      } else {
        _stripAccents(c, out);
      }
    }
    return String.fromCharCodes(out).toLowerCase().runes.toList();
  }

  /// Canonical decomposition without its marks: "é" is "e", a lone accent
  /// is nothing.
  static void _stripAccents(int c, List<int> out) {
    if (_in(markRanges, c)) return;
    if (c >= 0xAC00 && c <= 0xD7A3) {
      // A Hangul syllable decomposes into its letters.
      final s = c - 0xAC00;
      out
        ..add(0x1100 + s ~/ 588)
        ..add(0x1161 + (s % 588) ~/ 28);
      if (s % 28 != 0) out.add(0x11A7 + s % 28);
      return;
    }
    final i = _find(decomposedFrom, c);
    if (i < 0) {
      out.add(c);
    } else {
      out.addAll(decomposedTo[i].runes);
    }
  }

  static bool _isCjk(int c) =>
      (c >= 0x4E00 && c <= 0x9FFF) ||
      (c >= 0x3400 && c <= 0x4DBF) ||
      (c >= 0x20000 && c <= 0x2A6DF) ||
      (c >= 0x2A700 && c <= 0x2B73F) ||
      (c >= 0x2B740 && c <= 0x2B81F) ||
      (c >= 0x2B820 && c <= 0x2CEAF) ||
      (c >= 0xF900 && c <= 0xFAFF) ||
      (c >= 0x2F800 && c <= 0x2FA1F);

  /// Whether [c] is in [ranges] (sorted start, end pairs).
  static bool _in(List<int> ranges, int c) {
    var lo = 0, hi = ranges.length ~/ 2 - 1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (c < ranges[mid * 2]) {
        hi = mid - 1;
      } else if (c > ranges[mid * 2 + 1]) {
        lo = mid + 1;
      } else {
        return true;
      }
    }
    return false;
  }

  static int _find(List<int> sorted, int c) {
    var lo = 0, hi = sorted.length - 1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (sorted[mid] == c) return mid;
      if (sorted[mid] < c) {
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return -1;
  }
}
