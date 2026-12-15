import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:me_diary/diary/ai/wordpiece.dart';

/// The ids must match the Python `tokenizers` library's for e5-small, or the
/// model reads nonsense. tokenizer-golden.json comes from there (tool/ai/golden.py).
void main() {
  final tok = WordPiece.parse(File('test/fixtures/ai/e5-small-vocab.txt').readAsStringSync());
  final golden = (jsonDecode(File('test/fixtures/ai/tokenizer-golden.json').readAsStringSync()) as List).cast<Map<String, dynamic>>();

  for (final g in golden) {
    final text = g['text'] as String;
    test('same ids as the reference: ${text.length > 40 ? '${text.substring(0, 40)}…' : text}', () {
      expect(tok.encode(text), (g['ids'] as List).cast<int>());
    });
  }
}
