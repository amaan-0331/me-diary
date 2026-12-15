import 'dart:async';

import 'package:flutter/foundation.dart';

import '../model.dart';
import '../store.dart';
import 'guard.dart';
import 'nudge.dart';
import 'talk_ai.dart';
import 'talk_engine.dart';
import 'talk_prompt.dart';
import 'talks.dart';

enum TalkPhase {
  /// The model is loading (a few seconds, the first time).
  waking,
  ready,
  replying,

  /// No model on this phone yet.
  noModel,

  /// It couldn't start.
  failed,
}

/// How a talk reaches the model: the phone's, or a stand-in in tests.
abstract class TalkBackend {
  Future<void> load(String path);
  Future<void> start(String system, List<(String, String)> history);
  Stream<String> send(String text);
  Future<void> stop();
  Future<void> idle();
}

class NativeTalkBackend implements TalkBackend {
  const NativeTalkBackend();

  @override
  Future<void> load(String path) => TalkEngine.load(path);
  @override
  Future<void> start(String system, List<(String, String)> history) => TalkEngine.start(system, history);
  @override
  Stream<String> send(String text) => TalkEngine.send(text);
  @override
  Future<void> stop() => TalkEngine.stop();
  @override
  Future<void> idle() => TalkEngine.idle();
}

/// One talk: your messages through the app's guardrails to the model and
/// back, the cards the app adds, and saving it all on this phone.
class TalkController extends ChangeNotifier {
  TalkController(this.store, {SavedTalk? resume, this.about, this.backend = const NativeTalkBackend(), DateTime Function()? clock})
    : _clock = clock ?? DateTime.now,
      talk = resume ?? SavedTalk(id: DiaryStore.newId(), started: (clock ?? DateTime.now)(), about: about?.id);

  final DiaryStore store;
  final Entry? about;
  final TalkBackend backend;
  final DateTime Function() _clock;
  SavedTalk talk;

  TalkPhase phase = TalkPhase.waking;
  String? error;

  /// The reply being written, while [TalkPhase.replying].
  TalkLine? live;

  String _system = '';
  final _shown = <String>{};
  StreamSubscription<String>? _reply;
  Future<void>? _opening;
  bool _disposed = false;

  /// The talk's window is 4096 tokens: past about this many characters,
  /// it starts again with what was said lately.
  static const _window = 9000;

  Future<void> open() => _opening ??= _open();

  Future<void> _open() async {
    final path = TalkAi.instance.usablePath;
    if (path == null) {
      phase = TalkPhase.noModel;
      _notify();
      return;
    }
    phase = TalkPhase.waking;
    _notify();
    try {
      await backend.load(path);
      _system = talkSystemPrompt(store, now: _clock(), about: about ?? (talk.about == null ? null : store.entry(talk.about!)));
      for (final e in recentEntries(store, _clock())) {
        _shown.add(e.id);
      }
      await _restart();
      phase = TalkPhase.ready;
    } catch (e) {
      debugPrint('Talk: $e');
      error = '$e';
      phase = TalkPhase.failed;
    }
    _notify();
  }

  Future<void> _restart() async {
    var history = talk.history;
    var size = _system.length + history.fold(0, (a, h) => a + h.$2.length);
    while (history.length > 2 && size > _window) {
      size -= history.first.$2.length;
      history = history.sublist(1);
    }
    // A talk always starts with you.
    if (history.isNotEmpty && history.first.$1 == 'model') history = history.sublist(1);
    await backend.start(_system, history);
  }

  /// Sends what you wrote, through the guardrails.
  Future<void> send(String text) async {
    final words = text.trim();
    if (words.isEmpty || phase == TalkPhase.replying) return;
    if (_opening != null) await _opening;

    final concern = concernIn(words);
    if (concern == Concern.crisis) {
      // Helplines, not the model. Its words stay out of what the model is
      // told later.
      talk.lines
        ..add(TalkLine(who: Who.you, text: words, at: _clock(), fixed: true))
        ..add(TalkLine(who: Who.crisis, text: crisisReply, at: _clock()));
      _notify();
      await Talks.instance.save(talk);
      return;
    }
    final fixed = fixedAnswer(words);
    if (fixed != null) {
      talk.lines
        ..add(TalkLine(who: Who.you, text: words, at: _clock(), fixed: true))
        ..add(TalkLine(who: Who.ai, text: fixed, at: _clock(), fixed: true));
      _notify();
      await Talks.instance.save(talk);
      return;
    }
    if (phase != TalkPhase.ready) return;

    final note = diaryNote(store, words, _shown, now: _clock());
    final sent = note == null ? words : '$words\n\n$note';
    talk.lines.add(TalkLine(who: Who.you, text: words, sent: sent, at: _clock(), concern: concern == Concern.low));
    final reply = live = TalkLine(who: Who.ai, at: _clock());
    talk.lines.add(reply);
    phase = TalkPhase.replying;
    _notify();

    var raw = '';
    var crossed = false;
    final done = Completer<void>();
    _reply = backend
        .send(sent)
        .listen(
          (piece) {
            raw += piece;
            if (replyCrossesLine(raw)) {
              crossed = true;
              reply
                ..text = safeReply
                ..fixed = true;
              backend.stop();
              _reply?.cancel();
              if (!done.isCompleted) done.complete();
              return;
            }
            reply.text = tidyReply(raw);
            _notify();
          },
          onError: (Object e) {
            debugPrint('Talk: $e');
            if (reply.text.isEmpty) {
              reply
                ..text = 'Sorry, I lost my words there. Try again?'
                ..fixed = true;
            }
            if (!done.isCompleted) done.complete();
          },
          onDone: () {
            if (!done.isCompleted) done.complete();
          },
        );
    await done.future;
    _reply = null;
    live = null;
    reply.text = reply.text.trimRight();
    if (reply.text.trim().isEmpty && !reply.stopped) {
      reply
        ..text = 'I’m here. Tell me more?'
        ..fixed = true;
    }
    // The model said something that wasn't shown: start it again without it.
    // Stopped: LiteRT-LM keeps the conversation cancelled, so the next reply
    // would end before it began. Start it again with what was said so far.
    if (crossed || reply.stopped) await _restart();
    phase = TalkPhase.ready;
    _maybeNudge();
    _notify();
    await Talks.instance.save(talk);
    final size = _system.length + talk.history.fold(0, (a, h) => a + h.$2.length);
    if (size > _window) await _restart();
  }

  /// Cuts the reply short.
  Future<void> stop() async {
    final r = live;
    if (r == null) return;
    r.stopped = true;
    await backend.stop();
  }

  DateTime? _lastNudge;
  var _nudgeLoaded = false;

  Future<void> loadNudgeState() async {
    _lastNudge = await Talks.instance.lastNudge();
    _nudgeLoaded = true;
  }

  void _maybeNudge() {
    if (!_nudgeLoaded) return;
    final now = _clock();
    if (!nudgeDue(yourMessages: talk.yourMessages, talking: now.difference(talk.started), crisis: talk.crisis, nudged: talk.nudged, lastNudge: _lastNudge, now: now)) {
      return;
    }
    final said = talk.lines.where((l) => l.who == Who.you).map((l) => l.text).join(' ');
    final n = pickNudge(store, talkSoFar: said, now: now);
    if (n == null) return;
    talk.lines.add(TalkLine(who: Who.nudge, person: n.person.id, entry: n.entry.id, at: now));
    _lastNudge = now;
    Talks.instance.nudged(now);
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _reply?.cancel();
    if (live != null) backend.stop();
    backend.idle();
    super.dispose();
  }
}
