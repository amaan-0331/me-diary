import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

/// What the Health page shows, kept on this phone whether reports are on or
/// off: recent problems and AI runs, the heaviest screens, and how smooth
/// drawing has been. Only the app's own words and numbers.
class HealthLog extends ChangeNotifier {
  HealthLog._();

  static final instance = HealthLog._();

  static const _keep = 40;

  File? _file;
  Timer? _saveSoon;

  final items = <HealthItem>[];

  /// Each screen's highest app memory seen, and its slow frames.
  final screenRss = <String, int>{};
  final screenSlow = <String, int>{};

  /// Frames drawn since the app started, slow ones (late for the screen's
  /// refresh) and frozen ones (over 700 ms: a visible hitch).
  int frames = 0, slow = 0, frozen = 0;

  /// The screen now, for the frame counts.
  String screen = '/';

  Future<void> init(Directory dir) async {
    _file = File('${dir.path}/health.json');
    try {
      final j = jsonDecode(await _file!.readAsString()) as Map;
      items.addAll([for (final i in j['items'] as List? ?? const []) HealthItem.fromJson((i as Map).cast())]);
      screenRss.addAll((j['screenRss'] as Map? ?? const {}).cast());
    } catch (_) {
      // First run, or nothing yet.
    }
    _watchFrames();
    notifyListeners();
  }

  void add(String kind, String title, [String? detail]) {
    items.insert(0, HealthItem(at: DateTime.now(), kind: kind, title: title, detail: detail));
    if (items.length > _keep) items.removeRange(_keep, items.length);
    _changed();
  }

  void sawMemory(String screen, int rss) {
    if (rss <= (screenRss[screen] ?? 0)) return;
    screenRss[screen] = rss;
    _changed();
  }

  void clear() {
    items.clear();
    screenRss.clear();
    screenSlow.clear();
    frames = slow = frozen = 0;
    _changed();
  }

  void _changed() {
    notifyListeners();
    if (_file == null) return;
    _saveSoon?.cancel();
    _saveSoon = Timer(const Duration(seconds: 2), _save);
  }

  Future<void> _save() async {
    final f = _file;
    if (f == null) return;
    try {
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(
        jsonEncode({
          'items': [for (final i in items) i.toJson()],
          'screenRss': screenRss,
        }),
      );
      await tmp.rename(f.path);
    } catch (_) {}
  }

  var _watching = false;

  void _watchFrames() {
    if (_watching) return;
    _watching = true;
    SchedulerBinding.instance.addTimingsCallback(_timings);
  }

  void _timings(List<FrameTiming> timings) {
    final rate = PlatformDispatcher.instance.views.firstOrNull?.display.refreshRate ?? 60;
    final budget = Duration(microseconds: (1e6 / (rate <= 0 ? 60 : rate)).round());
    var late = 0;
    for (final t in timings) {
      frames++;
      // Building and drawing run side by side, a frame apart: a frame is late
      // when either one overruns the screen's refresh.
      final took = t.buildDuration > t.rasterDuration ? t.buildDuration : t.rasterDuration;
      if (took > const Duration(milliseconds: 700)) {
        frozen++;
        late++;
      } else if (took > budget) {
        slow++;
        late++;
      }
    }
    if (late > 0) screenSlow[screen] = (screenSlow[screen] ?? 0) + late;
  }
}

class HealthItem {
  const HealthItem({required this.at, required this.kind, required this.title, this.detail});

  final DateTime at;

  /// "error", "ai", "memory", "note" or "slow".
  final String kind;
  final String title;
  final String? detail;

  factory HealthItem.fromJson(Map<String, Object?> j) =>
      HealthItem(at: DateTime.fromMillisecondsSinceEpoch(j['at'] as int), kind: j['kind'] as String, title: j['title'] as String, detail: j['detail'] as String?);

  Map<String, Object?> toJson() => {'at': at.millisecondsSinceEpoch, 'kind': kind, 'title': title, 'detail': ?detail};
}
