import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'store.dart';

/// How often the Drive backup runs by itself.
enum BackupFrequency {
  write('After I write'),
  daily('Daily'),
  weekly('Weekly'),
  monthly('Monthly'),
  manual('Only when I tap “Back up”');

  const BackupFrequency(this.label);

  final String label;
}

/// Where the Drive backup is at, as Android keeps it (DriveBackup.kt).
class BackupStatus {
  const BackupStatus({
    this.enabled = false,
    this.account,
    this.lastAt,
    this.size,
    this.error,
    this.frequency = BackupFrequency.write,
    this.cellular = false,
    this.running = false,
    this.needsSignIn = false,
    this.localOn = true,
    this.localWhere,
    this.localAt,
    this.localSize,
    this.localError,
  });

  factory BackupStatus.from(Map<String, Object?> m) => BackupStatus(
        enabled: m['enabled'] == true,
        account: m['account'] as String?,
        lastAt: switch (m['lastAt']) { final int ms => DateTime.fromMillisecondsSinceEpoch(ms), _ => null },
        size: m['size'] as int?,
        error: m['error'] as String?,
        frequency: BackupFrequency.values.asNameMap()[m['frequency']] ?? BackupFrequency.write,
        cellular: m['cellular'] == true,
        running: m['running'] == true,
        needsSignIn: m['signIn'] == true,
        localOn: m['localOn'] != false,
        localWhere: m['localWhere'] as String?,
        localAt: switch (m['localAt']) { final int ms => DateTime.fromMillisecondsSinceEpoch(ms), _ => null },
        localSize: m['localSize'] as int?,
        localError: m['localError'] as String?,
      );

  /// Backing up (after signing in and choosing what to do with a backup already in Drive).
  final bool enabled;

  /// The Google account the backup goes to.
  final String? account;
  final DateTime? lastAt;

  /// Bytes the backup takes up in Drive.
  final int? size;

  /// Why the last backup didn't work; cleared by the next one that does.
  final String? error;
  final BackupFrequency frequency;

  /// May use mobile data; otherwise backups wait for Wi-Fi.
  final bool cellular;
  final bool running;

  /// Google wants you to sign in again before backups can go on.
  final bool needsSignIn;

  /// The copy on the phone (LocalBackup.kt): on unless turned off.
  final bool localOn;

  /// Where it is, like "Documents/Me/Me diary backup.zip".
  final String? localWhere;
  final DateTime? localAt;
  final int? localSize;
  final String? localError;
}

/// The diary's Google Drive backup, the way WhatsApp does it: sign in to
/// Google once, and Me keeps a copy of everything, words and photos, in
/// Drive's hidden app folder (only Me can see it). Android does the work
/// (DriveBackup.kt), in the background through WorkManager, so it runs
/// even when Me is closed: after you write, or daily, weekly or monthly.
///
/// Each photo is uploaded once, so a backup after writing sends little
/// more than the words.
///
/// There's also a copy on the phone itself (LocalBackup.kt): one zip in
/// Documents/Me, outside Me's own storage, so it stays when Me is
/// uninstalled. It's on unless turned off, and saved a little after you write.
///
/// (Android's own backup to your Google account also carries the words,
/// but not the photos; see data_extraction_rules.xml.)
abstract final class Backup {
  static const _channel = MethodChannel('me/backup');

  static final status = ValueNotifier(const BackupStatus());

  /// (done, total) while photos go up or come down.
  static final progress = ValueNotifier<(int, int)?>(null);

  static var _listening = false;

  static Future<void> refresh() async {
    if (!_listening) {
      _listening = true;
      _channel.setMethodCallHandler(_handle);
    }
    try {
      final m = await _channel.invokeMapMethod<String, Object?>('status');
      if (m != null) status.value = BackupStatus.from(m);
    } on MissingPluginException {
      // Tests, and anywhere but Android.
    }
  }

  static Future<Object?> _handle(MethodCall call) async {
    switch (call.method) {
      case 'changed':
        await refresh();
      case 'progress':
        final l = call.arguments as List;
        progress.value = (l[0] as int, l[1] as int);
    }
    return null;
  }

  /// Google's account picker, then its "Allow Me" screen. The account, or
  /// null if you backed out. Doesn't start backing up yet: see [enable].
  static Future<String?> connect() async {
    await refresh();
    return _channel.invokeMethod<String>('connect');
  }

  static Future<void> enable() => _channel.invokeMethod('enable');

  static Future<void> configure({BackupFrequency? frequency, bool? cellular}) =>
      _channel.invokeMethod('configure', {'frequency': frequency?.name, 'cellular': cellular});

  /// Stops backing up and signs out. What's in Drive stays there.
  static Future<void> turnOff() => _channel.invokeMethod('turnOff');

  /// Backs up now, on any connection. Throws [PlatformException] if it can't.
  static Future<void> backUp() async {
    progress.value = null;
    try {
      await _channel.invokeMethod('backUp');
    } finally {
      progress.value = null;
    }
  }

  /// After writing: the copy on the phone, and a Drive backup once the
  /// network allows (if that's the setting).
  static Future<void> soon() => _channel.invokeMethod('soon');

  /// Changed since the last Drive backup or copy on the phone.
  static bool pending(DiaryStore s) {
    final st = status.value;
    final change = s.settings['lastChange'] as int? ?? 0;
    bool since(DateTime? t) => change > (t?.millisecondsSinceEpoch ?? 0);
    return (st.enabled && since(st.lastAt)) || (st.localOn && since(st.localAt));
  }

  static Future<void> setLocal(bool on) => _channel.invokeMethod('localOn', {'on': on});

  /// Saves the copy on the phone now. Throws [PlatformException] if it can't.
  static Future<void> saveLocal() => _channel.invokeMethod('saveLocal');

  /// Android's file picker, opened at Documents/Me (or Documents/AMN, to move
  /// a diary over from AMN). The backup picked there, opened and checked, or
  /// null if none was picked. Once restored, that file is the copy kept up to
  /// date (AMN's file stays AMN's: Me makes its own in Documents/Me).
  static Future<RestorePlan?> openLocal() async {
    final m = await _channel.invokeMapMethod<String, Object?>('openLocal');
    if (m == null) return null;
    final file = File(m['path'] as String);
    final json = jsonDecode(await file.readAsString());
    file.deleteSync();
    if (json is! Map<String, Object?> || json['entries'] is! List) throw const FormatException('That file isn’t a diary backup.');
    return RestorePlan._(
      json,
      (staging) => _channel.invokeMethod('stageLocal', {'zip': m['zip'], 'path': staging}),
      photos: m['photos'] as int,
      name: m['name'] as String?,
      after: () => _channel.invokeMethod('adoptLocal', {'uri': m['uri'], 'name': m['name']}),
    );
  }

  /// The newest backup in Drive, opened and checked, or null if there's none.
  static Future<RestorePlan?> find() async {
    final m = await _channel.invokeMapMethod<String, Object?>('find');
    if (m == null) return null;
    final file = File(m['path'] as String);
    final json = jsonDecode(await file.readAsString());
    file.deleteSync();
    if (json is! Map<String, Object?> || json['entries'] is! List) throw const FormatException('The backup in Drive can’t be read.');
    return RestorePlan._(
      json,
      (staging) async {
        progress.value = null;
        try {
          await _channel.invokeMethod('downloadPhotos', {'path': staging});
        } finally {
          progress.value = null;
        }
      },
      photos: m['photos'] as int,
      at: DateTime.fromMillisecondsSinceEpoch(m['at'] as int),
      size: m['size'] as int,
    );
  }
}

/// A backup, opened and checked, ready to replace the diary.
class RestorePlan {
  RestorePlan._(this.json, this._stage, {required this.photos, this.at, this.size, this.name, this._after});

  /// From Drive: when it was made, and its size there.
  final DateTime? at;
  final int? size;

  /// From the phone: the file's name.
  final String? name;
  final Future<void> Function()? _after;

  final Map<String, Object?> json;
  final int photos;
  final Future<void> Function(String staging) _stage;

  int get entries => (json['entries'] as List).length;

  /// Replaces everything in the diary with this backup.
  Future<void> apply(DiaryStore s) async {
    final staging = Directory('${s.dir.path}/photos.restore');
    if (staging.existsSync()) staging.deleteSync(recursive: true);
    staging.createSync(recursive: true);
    await _stage(staging.path);
    final photos = s.photosDir;
    if (photos.existsSync()) photos.deleteSync(recursive: true);
    staging.renameSync(photos.path);
    await s.replaceWith(json);
    await _after?.call();
  }
}

/// While the diary is open: asks for a backup a little while after a
/// change, and straight away when you leave the app or the diary. (Android
/// saves the copy on the phone then, and backs up to Drive when the network
/// allows if that's set to "After I write"; daily, weekly or monthly Drive
/// backups are scheduled there.)
class BackupWatcher extends StatefulWidget {
  const BackupWatcher({super.key, required this.child});

  final Widget child;

  @override
  State<BackupWatcher> createState() => _BackupWatcherState();
}

class _BackupWatcherState extends State<BackupWatcher> {
  DiaryStore? _store;
  Timer? _timer;
  late final AppLifecycleListener _life = AppLifecycleListener(onHide: _now, onShow: Backup.refresh);

  @override
  void initState() {
    super.initState();
    Backup.refresh();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final s = DiaryScope.maybeStore(context);
    if (s != _store) {
      _store?.removeListener(_changed);
      _store = s?..addListener(_changed);
      _life;
    }
  }

  void _changed() {
    final s = _store;
    if (s == null || !Backup.pending(s)) return;
    _timer?.cancel();
    _timer = Timer(const Duration(seconds: 30), _now);
  }

  void _now() {
    _timer?.cancel();
    final s = _store;
    if (s == null || !Backup.pending(s)) return;
    // The words have to be on disk before Android copies them.
    s.flush().then((_) => Backup.soon());
  }

  @override
  void dispose() {
    _now();
    _store?.removeListener(_changed);
    _life.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
