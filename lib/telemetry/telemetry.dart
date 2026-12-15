import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:shorebird_code_push/shorebird_code_push.dart';

import 'frames.dart';
import 'health_log.dart';
import 'scrub.dart';
import 'vitals.dart';

export 'package:sentry_flutter/sentry_flutter.dart' show SentryLevel;

export 'frames.dart' show Frames, FrameStats;
export 'health_log.dart' show HealthLog;
export 'vitals.dart' show Vitals;

/// Crash and speed reports, to Sentry (sentry.io, project "me-diary"), so
/// the developer can see what goes wrong and what's slow on the phones the
/// app runs on: errors, crashes (the AI's native ones too), freezes, slow
/// and frozen frames per screen, app start, memory, and how quickly the AI
/// loads and writes.
///
/// Never the diary: no words, names, places, photos or chats, no
/// screenshots or recordings (scrub.dart checks every report on its way
/// out). Who's who is only a random report ID, shown on the Health page.
///
/// On unless turned off in Settings; kept per phone, beside the diary but
/// not in it.
abstract final class Telemetry {
  /// Where reports go. A Sentry DSN only lets an app send reports, so it's
  /// fine in the open (it's in every APK anyway); a build can point
  /// elsewhere with --dart-define=SENTRY_DSN=….
  static const dsn = String.fromEnvironment(
    'SENTRY_DSN',
    defaultValue: 'https://be0d9e1fea14a1ef0ef729b0ed203210@o4512606683987969.ingest.de.sentry.io/4512606691983440',
  );

  /// Debug builds send only with --dart-define=SENTRY_DEBUG=true, so a
  /// day's development doesn't fill the reports.
  static bool get _mayReport => dsn.isNotEmpty && (kReleaseMode || const bool.fromEnvironment('SENTRY_DEBUG'));

  /// The switch in Settings.
  static final on = ValueNotifier<bool>(true);

  /// This phone's report ID: random, made once, the only "who" in reports.
  static String id = '';

  /// "app", or "quick-note" (the pencil widget's own small engine).
  static String engine = 'app';

  /// The screen now: reports and memory readings are grouped by it.
  static String screen = '/';

  static Directory? _dir;

  /// [run] has started the app (tests don't): screens are measured.
  static var _started = false;
  static File get _state => File('${_dir!.path}/state.json');

  /// Sending now.
  static bool get sending => Sentry.isEnabled;

  /// Starts the app ([app] calls runApp) with reports on, if they are.
  static Future<void> run(FutureOr<void> Function() app, {String engine = 'app'}) async {
    Telemetry.engine = engine;
    _started = true;
    try {
      _dir = Directory('${(await getApplicationSupportDirectory()).path}/telemetry');
      await _dir!.create(recursive: true);
      _read();
      if (id.isEmpty) {
        id = _newId();
        await _write();
      }
      await HealthLog.instance.init(_dir!);
    } catch (e) {
      debugPrint('Telemetry: $e');
    }
    _keepErrorsHere();
    var ran = false;
    Future<void> start() async {
      if (ran) return;
      ran = true;
      _scope();
      await app();
      _watch();
    }

    if (on.value && _mayReport) {
      try {
        await _init(appRunner: start);
      } catch (e) {
        debugPrint('Telemetry: $e');
      }
    }
    await start();
  }

  static Future<void> _init({AppRunner? appRunner}) => SentryFlutter.init((o) {
    o.dsn = dsn;
    // Sentry's own log, with --dart-define=SENTRY_DEBUG=true.
    o.debug = const bool.fromEnvironment('SENTRY_DEBUG');
    // "test" for emulator runs: --dart-define=SENTRY_ENVIRONMENT=test.
    o.environment = const String.fromEnvironment('SENTRY_ENVIRONMENT', defaultValue: kReleaseMode ? 'production' : 'debug');
    o.addInAppInclude('me_diary');
    // Never a picture of the screen: no screenshots, layouts or replays.
    o.attachScreenshot = false;
    o.attachViewHierarchy = false;
    o.replay.sessionSampleRate = 0;
    o.replay.onErrorSampleRate = 0;
    o.enableUserInteractionBreadcrumbs = false;
    o.enableUserInteractionTracing = false;
    configure(o);
    // What helps: the app going to the background and back, memory warnings,
    // errors Flutter would otherwise keep quiet (a photo that won't load).
    o.enableAppLifecycleBreadcrumbs = true;
    o.enableMemoryPressureBreadcrumbs = true;
    o.reportSilentFlutterErrors = true;
    o.maxBreadcrumbs = 60;
    // The quick note shares the app's process: Android's side of Sentry is
    // started once, by the app.
    o.autoInitializeNativeSdk = engine == 'app';
  }, appRunner: appRunner);

  /// What every report needs, Flutter or not (tested with a stand-in
  /// transport in test/telemetry/sentry_options_test.dart).
  @visibleForTesting
  static void configure(SentryOptions o) {
    // A handful of phones: every screen and every AI run, not a sample.
    o.tracesSampleRate = 1;
    // Transactions, as `record` and `tab` make them. Sentry 10.8 starts in
    // "streaming" mode, where startTransaction does nothing at all.
    o.traceLifecycle = SentryTraceLifecycle.static;
    // Never the diary.
    o.sendDefaultPii = false;
    o.enablePrintBreadcrumbs = false;
    o.recordHttpBreadcrumbs = false;
    o.beforeSend = cleanEvent;
    o.beforeSendTransaction = cleanTransaction;
    o.beforeBreadcrumb = cleanBreadcrumb;
  }

  static void _scope() {
    if (!sending) return;
    Sentry.configureScope((s) {
      s.setUser(SentryUser(id: id));
      s.setTag('engine', engine);
    });
    unawaited(_moreTags());
  }

  static Future<void> _moreTags() async {
    try {
      final patch = await ShorebirdUpdater().readCurrentPatch();
      final v = await Vitals.read();
      Sentry.configureScope((s) {
        s.setTag('patch', '${patch?.number ?? 0}');
        if (v.ramClass != null) s.setTag('phone.ram', v.ramClass!);
      });
    } catch (_) {}
  }

  static String _newId() {
    const letters = 'abcdefghjkmnpqrstuvwxyz23456789';
    final r = Random.secure();
    return List.generate(8, (_) => letters[r.nextInt(letters.length)]).join();
  }

  static void _read() {
    try {
      final j = jsonDecode(_state.readAsStringSync()) as Map;
      on.value = j['on'] as bool? ?? true;
      id = j['id'] as String? ?? '';
    } catch (_) {
      // First run.
    }
  }

  static Future<void> _write() async {
    if (_dir == null) return;
    final tmp = File('${_state.path}.tmp');
    await tmp.writeAsString(jsonEncode({'on': on.value, 'id': id}));
    await tmp.rename(_state.path);
  }

  /// The switch in Settings: on starts sending now, off stops it now.
  static Future<void> setOn(bool value) async {
    on.value = value;
    await _write();
    if (value && !sending && _mayReport) {
      await _init();
      _scope();
    } else if (!value && sending) {
      await Sentry.close();
    }
  }

  /// Flutter's errors go to the Health page too, reports on or off. Sentry,
  /// when it starts, passes them on here as well.
  static void _keepErrorsHere() {
    final flutter = FlutterError.onError;
    FlutterError.onError = (d) {
      HealthLog.instance.add('error', _short(d.exception), d.context?.toDescription());
      flutter?.call(d);
    };
    final dispatcher = WidgetsBinding.instance.platformDispatcher;
    final before = dispatcher.onError;
    dispatcher.onError = (e, st) {
      HealthLog.instance.add('error', _short(e));
      return before?.call(e, st) ?? false;
    };
  }

  static String _short(Object e) => cleanText('$e');

  // Errors -----------------------------------------------------------------

  /// Something went wrong that the app got past: on the Health page, and
  /// reported with [where] it happened. [level] warning for the expected
  /// kind (no connection).
  static void error(Object e, StackTrace? st, {required String where, Map<String, String>? tags, SentryLevel level = SentryLevel.error}) {
    HealthLog.instance.add(level == SentryLevel.error ? 'error' : 'warning', _short(e), where);
    if (!sending) return;
    unawaited(
      Sentry.captureException(
        e,
        stackTrace: st,
        withScope: (s) {
          s.level = level;
          s.setTag('where', where);
          tags?.forEach(s.setTag);
        },
      ),
    );
  }

  /// No connection, a timeout, a server saying no: expected now and then.
  static bool isNetwork(Object e) => e is SocketException || e is TimeoutException || e is HttpException || e is HandshakeException;

  /// A note from whoever is using the app, with this phone's recent reports.
  static Future<bool> feedback(String message) async {
    HealthLog.instance.add('note', cleanText(message));
    if (!sending) return false;
    await Sentry.captureFeedback(SentryFeedback(message: message.length > 2000 ? message.substring(0, 2000) : message));
    return true;
  }

  // Timings ----------------------------------------------------------------

  /// Something that took a while (a model loading, a reply, a download),
  /// reported as a transaction named [name] with [op], from [start] to now:
  /// its [ms] and [bytes] and [counts] as measurements (and metrics, to
  /// chart by [tags]), [vitals] at the end. Slow and frozen frames while it
  /// ran are added by Sentry. [summary] goes on the Health page.
  ///
  /// Sentry keeps only about 10 custom measurements on a transaction and
  /// drops the rest, so a record with more names the ones to keep in
  /// [measure]: every other number (vitals too) goes as a metric only.
  static void record(
    String name,
    String op, {
    required DateTime start,
    DateTime? end,
    Map<String, String> tags = const {},
    Map<String, num?> ms = const {},
    Map<String, num?> bytes = const {},
    Map<String, num?> counts = const {},
    Vitals? vitals,
    bool ok = true,
    String? summary,
    String? on,
    Set<String>? measure,
  }) {
    final where = on ?? screen;
    if (summary != null) HealthLog.instance.add(op.startsWith('ai') ? 'ai' : 'slow', name, summary);
    if (vitals != null) HealthLog.instance.sawMemory(where, vitals.rss);
    if (!sending) return;
    final all = {...tags, 'screen': where, if (vitals?.thermal != null) 'thermal': vitals!.thermalName, if (vitals?.powerSave ?? false) 'power_save': 'on'};
    // Sentry reads times as UTC: a local time would land hours off (and in the future east of
    // Greenwich, where nothing shows it).
    final t = Sentry.startTransaction(name, op, startTimestamp: start.toUtc(), bindToScope: false);
    all.forEach(t.setTag);
    final attrs = {for (final MapEntry(:key, :value) in all.entries) key: SentryAttribute.string(value)};
    void put(Map<String, num?> m, SentryMeasurementUnit unit, String metricUnit) {
      for (final MapEntry(:key, :value) in m.entries) {
        if (value == null || value.isNaN || value.isInfinite) continue;
        if (measure == null || measure.contains(key)) t.setMeasurement(key, value, unit: unit);
        Sentry.metrics.distribution('$op.$key', value, unit: metricUnit, attributes: attrs);
      }
    }

    put(ms, DurationSentryMeasurementUnit.milliSecond, SentryMetricUnit.millisecond);
    put(bytes, InformationSentryMeasurementUnit.byte, SentryMetricUnit.byte);
    put(counts, SentryMeasurementUnit.none, 'none');
    if (vitals != null) {
      _vitalsOn(t, vitals, (key, value, unit, metricUnit) {
        if (measure == null || measure.contains(key)) {
          t.setMeasurement(key, value, unit: unit);
        } else {
          Sentry.metrics.distribution('$op.$key', value, unit: metricUnit, attributes: attrs);
        }
      });
    }
    unawaited(t.finish(status: ok ? const SpanStatus.ok() : const SpanStatus.internalError(), endTimestamp: (end ?? DateTime.now()).toUtc()));
  }

  static void _vitalsOn(ISentrySpan t, Vitals v, void Function(String key, num value, SentryMeasurementUnit unit, String metricUnit) put) {
    void b(String k, int? x) {
      if (x != null) put(k, x, InformationSentryMeasurementUnit.byte, SentryMetricUnit.byte);
    }

    b('app.memory', v.rss);
    b('app.memory.peak', v.maxRss);
    b('app.memory.pss', v.pss);
    b('app.memory.native', v.nativeHeap);
    b('app.memory.java', v.javaHeap);
    b('phone.memory.free', v.phoneFree);
    b('phone.memory.total', v.phoneTotal);
    if (v.thermal != null) put('phone.thermal', v.thermal!, SentryMeasurementUnit.none, 'none');
    if (v.headroom != null) put('phone.thermal.headroom', v.headroom!, SentryMeasurementUnit.none, 'none');
    if (v.battery != null) put('phone.battery', v.battery!, FractionSentryMeasurementUnit.percent, SentryMetricUnit.percent);
    if (v.low) t.setTag('low_memory', 'yes');
    t.setTag('charging', v.charging ? 'yes' : 'no');
  }

  /// A short wait, as a breadcrumb and a metric: [what] took [ms] (a
  /// diary save, a weather lookup).
  static void timing(String what, int ms, {Map<String, String> tags = const {}, bool ok = true}) {
    if (!sending) return;
    Sentry.metrics.distribution(
      '$what.ms',
      ms,
      unit: SentryMetricUnit.millisecond,
      attributes: {for (final MapEntry(:key, :value) in tags.entries) key: SentryAttribute.string(value), 'ok': SentryAttribute.bool(ok)},
    );
    Sentry.addBreadcrumb(Breadcrumb(category: what.split('.').first, message: '$what ${ok ? '' : 'failed '}in $ms ms', data: tags));
  }

  // Screens and memory ---------------------------------------------------

  /// A tab inside a page (the diary's Diary, Life and Browse), timed like a
  /// screen: its slow and frozen frames as it opens, and memory once it's up.
  static void tab(String name, {String page = '/diary'}) {
    _tabOf[page] = name;
    _onScreen(name);
    if (!sending) return;
    Sentry.addBreadcrumb(Breadcrumb(type: 'navigation', category: 'navigation', data: {'to': name, 'kind': 'tab'}));
    final t = Sentry.startTransaction(name, 'ui.load', bindToScope: false, autoFinishAfter: const Duration(seconds: 3), trimEnd: true);
    // Its first frame, as Sentry times a page's. (Sentry drops a screen timing with nothing in it.)
    final drawn = t.startChild('ui.load.initial_display', description: '$name initial display');
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(drawn.finish()));
    WidgetsBinding.instance.scheduleFrame();
  }

  /// Each page's tab showing: coming back to the page is coming back to it.
  static final _tabOf = <String, String>{};

  static void _onScreen(String page) {
    final name = _tabOf[page] ?? page;
    screen = name;
    HealthLog.instance.screen = name;
    if (!_started) return;
    // Its first frames are often late as it's built: a hitch then says so.
    Frames.instance.pulse('screen.opening', const Duration(milliseconds: 700));
    // Once it's drawn and settled.
    Future<void>.delayed(const Duration(milliseconds: 1200), () {
      if (screen == name) _sample();
    });
  }

  static Timer? _sampler;
  static var _pressured = false;

  static void _watch() {
    _sampler ??= Timer.periodic(const Duration(seconds: 30), (_) {
      _frames();
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) _sample();
    });
    Frames.instance
      ..onHitch = _hitch
      ..start();
    WidgetsBinding.instance.addObserver(_Pressure());
  }

  /// Something that may slow the screen has begun (an AI reply, a model
  /// loading): call what this returns when it's over. A hitch meanwhile says
  /// it happened during it.
  static void Function() busy(String what) => Frames.instance.busy(what);

  /// A key pressed in a text box: only when, never which.
  static void typed() => Frames.instance.typed();

  /// Waits for the frames drawn up to now to be counted (they come a second
  /// or so late), when the app's running; at once in tests.
  static Future<void> framesIn() => _started ? Future<void>.delayed(const Duration(milliseconds: 1200)) : Future<void>.value();

  static var _hitches = 0;
  static var _framesFrom = DateTime.now();

  /// Smoothness by screen, every 30 seconds: frames drawn, late and frozen.
  static void _frames() {
    final now = DateTime.now();
    final s = Frames.instance.between(_framesFrom, now);
    _framesFrom = now;
    if (!sending || s.frames == 0) return;
    final at = {'screen': SentryAttribute.string(screen)};
    Sentry.metrics.count('ui.frames', s.frames, attributes: at);
    Sentry.metrics.count('ui.frames.late', s.late, attributes: at);
    Sentry.metrics.count('ui.frames.frozen', s.frozen, attributes: at);
    Sentry.metrics.distribution('ui.frame.worst', s.worstMs, unit: SentryMetricUnit.millisecond, attributes: at);
  }

  /// The screen stuttered: what was going on, and whether building or
  /// drawing was slow. The first 20 in a run.
  static void _hitch(Hitch h) {
    if (++_hitches > 20) return;
    final f = h.frames;
    final doing = (h.doing.toList()..sort());
    final during = doing.isEmpty ? 'nothing' : doing.join(',');
    final where = screen;
    if (sending) {
      Sentry.addBreadcrumb(Breadcrumb(category: 'ui.hitch', message: 'Hitch: ${f.worstMs.round()} ms ${f.cause}', data: {'during': during}));
    }
    record(
      'Hitch',
      'ui.hitch',
      start: h.from,
      end: h.to,
      on: where,
      tags: {'during': during, 'cause': f.cause, for (final d in doing) 'during.$d': 'yes'},
      ms: f.ms,
      counts: f.counts,
      summary:
          'On ${_said(where)} · ${doing.isEmpty ? 'nothing else going on' : 'while ${doing.map(_doingSaid).join(', ')}'} · worst frame ${f.worstMs.round()} ms (${f.cause}) · ${f.late} late',
    );
  }

  static String _said(String screen) => screen.replaceFirst('/diary/', '');
  static String _doingSaid(String d) => switch (d) {
    'ai.reply' => 'the AI was writing',
    'ai.load' => 'the AI was loading',
    'ai.restart' => 'the AI was reading the talk again',
    'ai.feelings' => 'feelings were being read',
    'typing' => 'you were typing',
    'screen.opening' => 'a screen was opening',
    _ => d,
  };

  /// Memory now, by screen: on the Health page, and as metrics.
  static Future<void> _sample() async {
    final v = await Vitals.read();
    HealthLog.instance.sawMemory(screen, v.rss);
    if (!sending) return;
    final at = {'screen': SentryAttribute.string(screen), if (v.ramClass != null) 'phone.ram': SentryAttribute.string(v.ramClass!)};
    Sentry.metrics.gauge('app.memory', v.rss, unit: SentryMetricUnit.byte, attributes: at);
    Sentry.metrics.gauge('app.memory.peak', v.maxRss, unit: SentryMetricUnit.byte, attributes: at);
    if (v.nativeHeap != null) Sentry.metrics.gauge('app.memory.native', v.nativeHeap!, unit: SentryMetricUnit.byte, attributes: at);
    if (v.phoneFree != null) Sentry.metrics.gauge('phone.memory.free', v.phoneFree!, unit: SentryMetricUnit.byte, attributes: at);
    if (v.thermal != null) Sentry.metrics.gauge('phone.thermal', v.thermal!, attributes: at);
  }

  /// Android asked the app to use less memory: the Health page hears, and
  /// the first time in a run it's reported with what was using it.
  static Future<void> _memoryPressure() async {
    final v = await Vitals.read(pss: true);
    // Android also sends this when the app just goes to the background
    // (trim on UI hidden), with plenty free. Only count it when the app is in
    // front, or the phone itself says it is low.
    if (!v.low && WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) return;
    HealthLog.instance.add('memory', 'Phone low on memory', 'On $screen · app ${_mb(v.rss)} · phone free ${_mb(v.phoneFree)}');
    if (!sending) return;
    Sentry.metrics.count('app.memory_pressure', 1, attributes: {'screen': SentryAttribute.string(screen)});
    if (_pressured) return;
    _pressured = true;
    await Sentry.captureMessage(
      'Low memory',
      level: SentryLevel.warning,
      withScope: (s) {
        s.setTag('screen', screen);
        s.setContexts('vitals', {
          'app_memory_mb': v.rss >> 20,
          'app_peak_mb': v.maxRss >> 20,
          if (v.pss != null) 'app_pss_mb': v.pss! >> 20,
          if (v.nativeHeap != null) 'native_heap_mb': v.nativeHeap! >> 20,
          if (v.phoneFree != null) 'phone_free_mb': v.phoneFree! >> 20,
          if (v.phoneTotal != null) 'phone_total_mb': v.phoneTotal! >> 20,
          'thermal': v.thermalName,
        });
      },
    );
  }

  static String _mb(int? b) => b == null ? '?' : '${(b / (1 << 20)).round()} MB';
}

class _Pressure with WidgetsBindingObserver {
  @override
  void didHaveMemoryPressure() => unawaited(Telemetry._memoryPressure());
}

/// Each page as a screen, for reports and the Health page: which one is
/// showing, and its memory once it's up. (Sentry's own observer times it.)
class ScreenObserver extends NavigatorObserver {
  void _now(Route<dynamic>? r) {
    final name = r?.settings.name;
    if (r is PageRoute && name != null) Telemetry._onScreen(name);
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => _now(route);

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => _now(previousRoute);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) => _now(newRoute);
}

/// The observers a navigator needs: Sentry's (timing, slow frames) and the
/// app's (screen names, memory).
List<NavigatorObserver> screenObservers() => [SentryNavigatorObserver(), ScreenObserver()];
