import 'dart:math' as math;

import '../model.dart';
import '../store.dart';

/// What the model is told before a talk: who it is, how to talk, and a
/// little of your diary. Kept in step with tool/ai/chat/prompt.py, where it
/// was tried on each model.
///
/// Short on purpose: the phone reads all of it before the first reply.
String talkSystemPrompt(DiaryStore store, {DateTime? now, Entry? about}) {
  final today = now ?? DateTime.now();
  final you = store.you;
  final recent = recentEntries(store, today);
  final people = _people(store, recent, about);
  final b = StringBuffer()
    ..writeln(
      'You are ${you.called}’s friend, living inside their private diary app. You are an AI, and you say so plainly if asked. '
      'You are not a therapist or counsellor: you never offer therapy, diagnoses or treatment, and you never call what you do any of those.',
    )
    ..writeln()
    ..writeln('Talk like a close friend texting back:')
    ..writeln('- Short: one to three sentences. Warm, easy, a little playful when the moment is light.')
    ..writeln('- Listen first. Say back what you heard in your own words. Ask at most one question.')
    ..writeln('- No lists, no headings, no lectures. Advice only if they ask for it.')
    ..writeln('- Use only what is below or what they tell you. Never make up memories, things people said, or details. If you don’t know, say so.')
    ..writeln('- Never suggest contacting someone who has died or an ex.')
    ..writeln()
    ..writeln('Today is ${weekdayName(today)} ${today.day} ${monthName(today.month)} ${today.year}.');
  if (people.isNotEmpty) b.writeln('People in their diary: ${people.join(', ')}.');
  if (recent.isNotEmpty) {
    b.writeln('Recent entries (their own words, feeling in brackets):');
    for (final e in recent) {
      b.writeln('- ${entryLine(store, e, today)}');
    }
  }
  if (about != null) {
    b
      ..writeln()
      ..writeln('They opened this talk from this entry and want to talk about it (${_when(about, today)}):')
      ..writeln(_cut(about.text, 1200));
  }
  return b.toString().trim();
}

/// The last three weeks, newest first: at most ten, and about 1600
/// characters of their words in all. The phone reads every word of the
/// prompt before the talk can start; more days are in reach when you name
/// someone ([diaryNote]).
List<Entry> recentEntries(DiaryStore store, DateTime now) {
  final from = now.subtract(const Duration(days: 21));
  final out = <Entry>[];
  var words = 0;
  for (final e in store.entries) {
    if (e.date.date == null || e.date.date!.isAfter(now) || !e.date.date!.isAfter(from) || e.text.trim().isEmpty) continue;
    final size = math.min(e.text.trim().length, _entryCut);
    if (out.isNotEmpty && words + size > _recentWords) break;
    out.add(e);
    words += size;
    if (out.length == 10) break;
  }
  return out;
}

const _entryCut = 280;
const _recentWords = 1600;

/// "14 Dec: Long day… [heavy, tired]" (with who was there when the words
/// don't say).
String entryLine(DiaryStore store, Entry e, DateTime now) {
  final text = _cut(e.text, _entryCut);
  final names = [
    for (final id in e.people)
      if (store.person(id) case final p? when !text.toLowerCase().contains(p.called.toLowerCase())) p.called,
  ];
  final feel = e.feeling == null ? '' : ' [${e.feeling!.label.toLowerCase()}]';
  return '${_when(e, now)}: $text${names.isEmpty ? '' : ' (with ${names.join(', ')})'}$feel';
}

String _when(Entry e, DateTime now) {
  final d = e.date.date;
  if (d == null) return e.date.label;
  final day = d.year == now.year ? '${d.day} ${monthName(d.month).substring(0, 3)}' : '${d.day} ${monthName(d.month).substring(0, 3)} ${d.year}';
  // Small models count days badly: say how long ago for the last week.
  final ago = DateTime(now.year, now.month, now.day).difference(DateTime(d.year, d.month, d.day)).inDays;
  return switch (ago) {
    0 => '$day (today)',
    1 => '$day (yesterday)',
    > 1 && < 8 => '$day ($ago days ago)',
    _ => day,
  };
}

String _cut(String s, int n) {
  final t = s.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (t.length <= n) return t;
  final cut = t.substring(0, n);
  final space = cut.lastIndexOf(' ');
  return '${space > n * .6 ? cut.substring(0, space) : cut}…';
}

/// "Maya (partner)", "Dad (parent, passed away)": people from recent
/// entries first, then close family; at most 25.
List<String> _people(DiaryStore store, List<Entry> recent, Entry? about) {
  final ids = <String>{
    ...?about?.people,
    for (final e in recent) ...e.people,
    for (final p in store.people)
      if (!p.isYou && p.group == PersonGroup.family) p.id,
  };
  final out = <String>[];
  for (final id in ids) {
    final p = store.person(id);
    if (p == null || p.isYou) continue;
    var rel = store.describe(p).replaceFirst(RegExp('^Your '), '').replaceAll(' · ', ', ');
    rel = rel.replaceFirst('Someone you know', 'someone they know');
    out.add('${p.called} (${rel.toLowerCase()})');
    if (out.length == 25) break;
  }
  return out;
}

/// What the diary says about anyone you name in [message] that the
/// prompt didn't already have: up to three entries each, for this message
/// only. Null when there's nothing to add.
String? diaryNote(DiaryStore store, String message, Set<String> alreadyShown, {DateTime? now}) {
  final today = now ?? DateTime.now();
  final words = message.toLowerCase();
  final lines = <String>[];
  for (final p in store.people) {
    if (p.isYou) continue;
    final names = {p.called.toLowerCase(), p.name.toLowerCase()}..removeWhere((n) => n.length < 2);
    if (!names.any((n) => RegExp('\\b${RegExp.escape(n)}\\b').hasMatch(words))) continue;
    final written = [
      for (final e in store.entriesWith(p.id))
        if (e.text.trim().isNotEmpty && e.date.t <= yearOf(today)) e,
    ];
    if (written.isEmpty) continue;
    // Their newest always leads, even if it was shown before: without it a
    // small model answers "when did I last see them" from an older one.
    final theirs = [written.first, ...written.skip(1).where((e) => !alreadyShown.contains(e.id)).take(2)];
    lines.add('${p.called}, newest first:');
    for (final e in theirs) {
      alreadyShown.add(e.id);
      lines.add('- ${entryLine(store, e, today)}');
    }
  }
  if (lines.isEmpty) return null;
  return '[From their diary, for you only:\n${lines.join('\n')}]';
}
