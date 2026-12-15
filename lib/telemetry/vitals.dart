import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';

/// How the phone and the app are doing at one moment: memory, heat,
/// battery, space. Numbers only (Health.kt and the Dart VM).
class Vitals {
  const Vitals({
    required this.rss,
    required this.maxRss,
    this.phoneTotal,
    this.phoneFree,
    this.lowAt,
    this.low = false,
    this.javaHeap,
    this.nativeHeap,
    this.pss,
    this.thermal,
    this.headroom,
    this.powerSave = false,
    this.battery,
    this.charging = false,
    this.diskFree,
    this.diskTotal,
    this.cores,
  });

  /// The app's memory in use now, and the most it has used since it
  /// started (the whole process: Dart, Java, native and model files read).
  final int rss, maxRss;

  /// The phone's memory, what's free, and where Android starts closing apps.
  final int? phoneTotal, phoneFree, lowAt;
  final bool low;

  final int? javaHeap, nativeHeap, pss;

  /// 0 (cool) to 6; 2 and up, the phone is slowing itself down.
  final int? thermal;
  final double? headroom;
  final bool powerSave;
  final int? battery;
  final bool charging;
  final int? diskFree, diskTotal, cores;

  static const _channel = MethodChannel('me/health');

  /// Now. [pss] also measures the app's fair share of memory, which takes a
  /// few ms: for AI runs and the Health page, not every screen.
  static Future<Vitals> read({bool pss = false}) async {
    Map<Object?, Object?>? m;
    try {
      m = await _channel.invokeMethod<Map<Object?, Object?>>('vitals', {'pss': pss});
    } catch (_) {
      // Tests, or the phone wouldn't say: the app's own numbers still count.
    }
    int? i(String k) => (m?[k] as num?)?.toInt();
    final rss = ProcessInfo.currentRss;
    return Vitals(
      rss: rss,
      // The two are read differently and can disagree by a few MB.
      maxRss: max(ProcessInfo.maxRss, rss),
      phoneTotal: i('phoneTotal'),
      phoneFree: i('phoneFree'),
      lowAt: i('lowAt'),
      low: m?['low'] == true,
      javaHeap: i('javaHeap'),
      nativeHeap: i('nativeHeap'),
      pss: i('pss'),
      thermal: i('thermal'),
      headroom: (m?['headroom'] as num?)?.toDouble(),
      powerSave: m?['powerSave'] == true,
      battery: i('battery'),
      charging: m?['charging'] == true,
      diskFree: i('diskFree'),
      diskTotal: i('diskTotal'),
      cores: i('cores'),
    );
  }

  /// The phone's memory as a class, for grouping reports: "4 GB", "8 GB"…
  String? get ramClass {
    final t = phoneTotal;
    if (t == null) return null;
    final gb = t / (1 << 30);
    for (final c in const [2, 3, 4, 6, 8, 12, 16, 24]) {
      if (gb <= c + .25) return '$c GB';
    }
    return '${gb.round()} GB';
  }

  static const thermalNames = ['cool', 'light', 'moderate', 'severe', 'critical', 'emergency', 'shutdown'];

  String get thermalName => thermal == null || thermal! < 0 || thermal! >= thermalNames.length ? 'unknown' : thermalNames[thermal!];
}
