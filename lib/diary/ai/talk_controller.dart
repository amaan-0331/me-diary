import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../telemetry/telemetry.dart';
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
  /// [mtp]: the model has a drafter, for quicker writing on the graphics chip.
  Future<Loaded?> load(String path, {bool mtp = false});
  Future<void> start(String system, List<(String, String)> history);

  /// [onStats]: how the reply was written and how full the talk's window
  /// is, once it's done.
  Stream<String> send(String text, {void Function(ReplyStats stats)? onStats});
  Future<void> stop();
  Future<void> idle();
}

class NativeTalkBackend implements TalkBackend {
  const NativeTalkBackend();

  @override
  Future<Loaded?> load(String path, {bool mtp = false}) => TalkEngine.load(path, mtp: mtp);
  @override
  Future<void> start(String system, List<(String, String)> history) => TalkEngine.start(system, history);
  @override
  Stream<String> send(String text, {void Function(ReplyStats stats)? onStats}) => TalkEngine.send(text, onStats: onStats);
  @override
  Future<void> stop() => TalkEngine.stop();
  @override
  Future<void> idle() => TalkEngine.idle();
}

/// One talk: your messages through the app's guardrails to the model and
/// back, the cards the app adds, and saving it all on this phone.
///
/// Listeners hear when lines come and go or the phase changes; the words of
/// the reply being written come on [written] instead, so only that reply is
/// drawn again for each.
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

  /// The reply being written, from the moment you send until it's done.
  TalkLine? live;

  /// The words of [live] so far, as they come.
  final written = ValueNotifier<String>('');

  /// Where the model runs and how long it took to load, for the speed
  /// details.
  Loaded? loaded;

  String _system = '';
  final _shown = <String>{};
  StreamSubscription<String>? _reply;
  Future<void>? _opening;

  /// The talk starting again (after Stop, or when its window fills): a
  /// message waits for it.
  Future<void>? _restarting;
  bool _disposed = false;

  /// The model's window is 4096 tokens. The phone says how full it is after
  /// each reply; past [_tokens] (room left for your next message, what the
  /// diary adds and a reply) the talk starts again with what was said lately.
  static const _tokens = 3000;

  /// Until the phone has said, or where it can't: about this many
  /// characters, which is under [_tokens] for English. Learned per talk from
  /// what the phone says, since other scripts take more tokens a letter.
  static const _window = 9000;
  double? _charsPerToken;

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
    _system = talkSystemPrompt(store, now: _clock(), about: about ?? (talk.about == null ? null : store.entry(talk.about!)));
    for (final e in recentEntries(store, _clock())) {
      _shown.add(e.id);
    }
    final model = TalkAi.instance.usable?.id ?? 'unknown';
    final start = DateTime.now();
    final before = Vitals.read(pss: true);
    final loading = Telemetry.busy('ai.load');
    try {
      final l = await backend.load(path, mtp: TalkAi.instance.usable?.mtp ?? false);
      if (l != null) loaded = l;
      final loadedAt = DateTime.now();
      // The phone reads the prompt here, before you've sent anything.
      await _restart();
      phase = live != null ? TalkPhase.replying : TalkPhase.ready;
      unawaited(_reportLoad(model, start, loadedAt, DateTime.now(), before));
    } catch (e, st) {
      debugPrint('Talk: $e');
      error = '$e';
      phase = TalkPhase.failed;
      Telemetry.error(e, st, where: 'talk.load', tags: {'model': model});
    } finally {
      loading();
    }
    _notify();
  }

  /// How the model loaded: where, how long, and the memory it took. Numbers
  /// only.
  Future<void> _reportLoad(String model, DateTime start, DateTime loadedAt, DateTime readyAt, Future<Vitals> before) async {
    final b = await before;
    final a = await Vitals.read(pss: true);
    await Telemetry.framesIn();
    final f = Frames.instance.between(start, readyAt);
    final l = loaded;
    final mode = l?.mode ?? 'unknown';
    Telemetry.record(
      'Talk: load model',
      'ai.talk.load',
      start: start,
      end: readyAt,
      tags: {
        'model': model,
        'mode': mode,
        if (l != null && l.threads > 0) 'threads': '${l.threads}',
        'warm': l == null || l.ms == 0 ? 'yes' : 'no',
        'frames.cause': f.cause,
      },
      ms: {'load': l?.ms, 'wait': loadedAt.difference(start).inMilliseconds, 'prefill': readyAt.difference(loadedAt).inMilliseconds, ...f.ms},
      counts: f.counts,
      bytes: {
        'app.memory.before': b.rss,
        'app.memory.added': a.rss - b.rss,
        if (a.pss != null && b.pss != null) 'app.memory.pss.added': a.pss! - b.pss!,
        'phone.memory.free.before': b.phoneFree,
      },
      vitals: a,
      measure: _loadMeasured,
      summary: '$model on ${mode.toUpperCase()} · loaded in ${l?.ms ?? 0} ms · app memory ${_mb(b.rss)} → ${_mb(a.rss)} · ${_late(f)}',
    );
  }

  /// How a reply went: how soon its first word came, how fast it wrote, and
  /// memory after. Never what was said.
  Future<void> _reportReply(ReplyStats? s, String outcome, DateTime start, DateTime end) async {
    final v = await Vitals.read(pss: true);
    await Telemetry.framesIn();
    final f = Frames.instance.between(start, end);
    final model = TalkAi.instance.usable?.id ?? 'unknown';
    final rate = s?.rate;
    Telemetry.record(
      'Talk: reply',
      'ai.talk.reply',
      start: start,
      end: end,
      ok: outcome != 'failed',
      tags: {'model': model, 'mode': s?.mode ?? loaded?.mode ?? 'unknown', 'outcome': outcome, 'frames.cause': f.cause, 'typed': f.keys > 0 ? 'yes' : 'no'},
      ms: {'first_word': s?.firstMs, 'writing': s?.ms, ...f.ms},
      counts: {
        ...f.counts,
        'tokens.read': s?.read,
        'tokens.written': s?.wrote,
        'tokens_per_second': rate,
        'read_per_second': s?.readRate,
        'window.used': s?.window,
        'window.full': s?.window == null ? null : s!.window! / s.max * 100,
      },
      vitals: v,
      measure: _replyMeasured,
      summary: s == null
          ? outcome
          : '${s.mode.toUpperCase()} · first word ${s.firstMs ?? '?'} ms · ${rate?.toStringAsFixed(1) ?? '?'} tok/s · app memory ${_mb(v.rss)} · ${_late(f)}',
    );
  }

  /// The ten numbers kept on each record in Sentry, which drops any past
  /// about ten: how it went, and how the screen kept up meanwhile. The rest
  /// still go as `ai.talk.*` metrics.
  static const _loadMeasured = {
    'load',
    'wait',
    'prefill',
    'frames',
    'frames.late',
    'frames.late_drawing',
    'frame.worst',
    'frame.worst_drawing',
    'app.memory',
    'app.memory.added',
  };
  static const _replyMeasured = {
    'first_word',
    'writing',
    'tokens_per_second',
    'frames',
    'frames.late',
    'frames.late_building',
    'frames.late_drawing',
    'frame.worst',
    'frame.worst_drawing',
    'app.memory',
  };

  static String _mb(int b) => '${(b / (1 << 20)).round()} MB';

  /// Late frames meanwhile, and what made them late.
  static String _late(FrameStats f) =>
      f.frames == 0 ? 'frames not counted' : '${f.late} of ${f.frames} frames late${f.late == 0 ? '' : ' (${f.cause}, worst ${f.worstMs.round()} ms)'}';

  int get _size => _system.length + talk.history.fold(0, (a, h) => a + h.$2.length);

  Future<void> _restart({int? budget}) {
    var history = talk.history;
    var size = _size;
    final room = budget ?? _window;
    while (history.length > 2 && size > room) {
      size -= history.first.$2.length;
      history = history.sublist(1);
    }
    // A talk always starts with you.
    if (history.isNotEmpty && history.first.$1 == 'model') history = history.sublist(1);
    return backend.start(_system, history);
  }

  /// Starts the talk again in the background: the reply's already shown,
  /// and your next message waits for it.
  void _restartSoon({int? budget}) {
    final before = _restarting;
    _restarting = () async {
      await before;
      final reading = Telemetry.busy('ai.restart');
      try {
        await _restart(budget: budget);
      } catch (e) {
        debugPrint('Talk: $e');
      } finally {
        reading();
      }
    }();
  }

  /// Sends what you wrote, through the guardrails. While the model is still
  /// waking it's shown at once, and goes when it's ready.
  Future<void> send(String text) async {
    final words = text.trim();
    if (words.isEmpty || live != null || phase == TalkPhase.replying) return;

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

    if (phase == TalkPhase.noModel || phase == TalkPhase.failed) return;

    final note = diaryNote(store, words, _shown, now: _clock());
    final sent = note == null ? words : '$words\n\n$note';
    talk.lines.add(TalkLine(who: Who.you, text: words, sent: sent, at: _clock(), concern: concern == Concern.low));
    final reply = live = TalkLine(who: Who.ai, at: _clock());
    talk.lines.add(reply);
    written.value = '';
    final waking = phase == TalkPhase.waking;
    if (!waking) phase = TalkPhase.replying;
    _notify();

    await _opening;
    await _restarting;
    if (phase == TalkPhase.failed) {
      reply
        ..text = 'I couldn’t wake up just now. Try again in a moment?'
        ..fixed = true;
      live = null;
      _notify();
      return;
    }
    phase = TalkPhase.replying;

    var raw = '';
    var crossed = false;
    var failed = false;
    var asked = false;
    var outcome = 'ok';
    final sentAt = DateTime.now();
    final replying = Telemetry.busy('ai.reply');
    int? tokens;
    final done = Completer<void>();
    if (reply.stopped) {
      done.complete();
    } else {
      asked = true;
      _reply = backend
          .send(
            sent,
            onStats: (s) {
              reply.stats = s;
              tokens = s.window;
            },
          )
          .listen(
            (piece) {
              raw += piece;
              if (replyCrossesLine(raw)) {
                crossed = true;
                outcome = 'guarded';
                reply
                  ..text = safeReply
                  ..fixed = true;
                backend.stop();
                _reply?.cancel();
                if (!done.isCompleted) done.complete();
                return;
              }
              reply.text = tidyReply(raw);
              if (!_disposed) written.value = reply.text;
            },
            onError: (Object e, StackTrace st) {
              debugPrint('Talk: $e');
              failed = true;
              outcome = 'failed';
              Telemetry.error(e, st, where: 'talk.reply', tags: {'model': TalkAi.instance.usable?.id ?? 'unknown', 'mode': loaded?.mode ?? 'unknown'});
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
    }
    await done.future;
    replying();
    if (asked) {
      if (reply.stopped && outcome == 'ok') outcome = 'stopped';
      unawaited(_reportReply(reply.stats, outcome, sentAt, DateTime.now()));
    }
    _reply = null;
    live = null;
    reply.text = reply.text.trimRight();
    if (reply.text.trim().isEmpty && !reply.stopped) {
      reply
        ..text = 'I’m here. Tell me more?'
        ..fixed = true;
    }
    phase = TalkPhase.ready;
    _maybeNudge();
    _notify();

    if (failed) {
      // Load again (on the processor, if the graphics chip was what failed)
      // and carry on from what was said.
      final path = TalkAi.instance.usablePath;
      _restarting = () async {
        final loading = Telemetry.busy('ai.load');
        try {
          if (path != null) loaded = await backend.load(path, mtp: TalkAi.instance.usable?.mtp ?? false) ?? loaded;
          await _restart();
        } catch (e, st) {
          debugPrint('Talk: $e');
          Telemetry.error(e, st, where: 'talk.reload', tags: {'model': TalkAi.instance.usable?.id ?? 'unknown'});
        } finally {
          loading();
        }
      }();
    } else if (crossed || (reply.stopped && asked)) {
      // The model said something that wasn't shown: start it again without
      // it. Stopped: LiteRT-LM keeps the conversation cancelled, so the next
      // reply would end before it began. Start it again with what was said.
      _restartSoon(budget: _budget());
    } else {
      final t = tokens;
      if (t != null && t > 0) _charsPerToken = _size / t;
      if (t != null ? t > _tokens : _size > _window) _restartSoon(budget: _budget());
    }
    await Talks.instance.save(talk);
  }

  /// What a talk starting again keeps, in characters: two thirds of the
  /// window, so it isn't starting again every message.
  int _budget() {
    final per = _charsPerToken;
    return per == null ? _window * 2 ~/ 3 : (_tokens * 2 / 3 * per).round();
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
    written.dispose();
    super.dispose();
  }
}
