import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'store.dart';

/// Keeps a copy of the diary, words and photos, in one zip file that you
/// choose with Android's own file picker: pick Google Drive there and the
/// copy lives in your Drive. Once chosen, it's updated by itself a little
/// after you write and whenever you leave the app.
///
/// (Android's own backup to your Google account also carries the words,
/// but not the photos; see data_extraction_rules.xml.)
abstract final class Backup {
  static const _channel = MethodChannel('amn/backup');
  static const fileName = 'AMN diary backup.zip';

  static String? uri(DiaryStore s) => s.settings['backupUri'] as String?;
  static String? name(DiaryStore s) => s.settings['backupName'] as String?;
  static DateTime? lastAt(DiaryStore s) {
    final ms = s.settings['backupAt'] as int?;
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  static String? lastError(DiaryStore s) => s.settings['backupError'] as String?;

  /// Changed since the last backup.
  static bool pending(DiaryStore s) {
    final change = s.settings['lastChange'] as int? ?? 0;
    final at = s.settings['backupAt'] as int? ?? 0;
    return uri(s) != null && change > at;
  }

  /// Asks where to keep the backup, then makes the first one.
  static Future<bool> choose(DiaryStore s) async {
    final picked = await _channel.invokeMapMethod<String, Object?>('create', {'name': fileName});
    if (picked == null) return false;
    s
      ..setSetting('backupUri', picked['uri'])
      ..setSetting('backupName', picked['name'] ?? fileName);
    return backUp(s);
  }

  static void stop(DiaryStore s) {
    for (final k in ['backupUri', 'backupName', 'backupAt', 'backupError']) {
      s.setSetting(k, null);
    }
  }

  static Future<bool>? _running;

  /// Writes the backup now. False (and [lastError] set) if it couldn't.
  static Future<bool> backUp(DiaryStore s) => _running ??= _backUp(s).whenComplete(() => _running = null);

  static Future<bool> _backUp(DiaryStore s) async {
    final target = uri(s);
    if (target == null) return false;
    try {
      await s.flush();
      final started = DateTime.now().millisecondsSinceEpoch;
      final zip = '${Directory.systemTemp.path}/diary-backup.zip';
      final dir = s.dir.path;
      await Isolate.run(() => _zip(dir, zip));
      await _channel.invokeMethod<void>('write', {'uri': target, 'path': zip});
      File(zip).deleteSync();
      s
        ..setSetting('backupAt', started)
        ..setSetting('backupError', null);
      return true;
    } on PlatformException catch (e) {
      s.setSetting('backupError', e.message ?? e.code);
    } catch (e) {
      s.setSetting('backupError', '$e');
    }
    return false;
  }

  static Future<void> _zip(String dir, String out) async {
    final enc = ZipFileEncoder()..create(out);
    await enc.addFile(File('$dir/diary.json'), 'diary.json');
    final photos = Directory('$dir/photos');
    if (photos.existsSync()) {
      for (final f in photos.listSync().whereType<File>()) {
        // Photos are already compressed; storing them is faster.
        await enc.addFile(f, 'photos/${f.uri.pathSegments.last}', 0);
      }
    }
    await enc.close();
  }

  /// Picks a backup file and reads it. Null if none was picked; throws
  /// [FormatException] if it isn't a diary backup.
  static Future<RestorePlan?> open() async {
    final picked = await _channel.invokeMapMethod<String, Object?>('open');
    if (picked == null) return null;
    final tmp = '${Directory.systemTemp.path}/diary-restore.zip';
    await _channel.invokeMethod<void>('read', {'uri': picked['uri'], 'path': tmp});
    return RestorePlan.read(tmp, picked['name'] as String? ?? 'backup');
  }
}

/// A backup, opened and checked, ready to replace the diary.
class RestorePlan {
  RestorePlan._(this.zip, this.name, this.json, this.entries, this.photos);

  final String zip;
  final String name;
  final Map<String, Object?> json;
  final int entries;
  final int photos;

  static Future<RestorePlan> read(String zip, String name) async {
    final (text, photos) = await Isolate.run(() {
      final archive = ZipDecoder().decodeStream(InputFileStream(zip));
      final json = archive.findFile('diary.json');
      if (json == null) throw const FormatException('That file isn’t a diary backup.');
      final text = utf8.decode(json.readBytes()!);
      return (text, archive.files.where((f) => f.isFile && f.name.startsWith('photos/')).length);
    });
    final json = jsonDecode(text);
    if (json is! Map<String, Object?> || json['entries'] is! List) throw const FormatException('That file isn’t a diary backup.');
    return RestorePlan._(zip, name, json, (json['entries'] as List).length, photos);
  }

  /// Replaces everything in the diary with this backup.
  Future<void> apply(DiaryStore s) async {
    final dir = s.dir.path;
    final zip = this.zip;
    await Isolate.run(() {
      final staging = Directory('$dir/photos.restore');
      if (staging.existsSync()) staging.deleteSync(recursive: true);
      staging.createSync(recursive: true);
      final archive = ZipDecoder().decodeStream(InputFileStream(zip));
      for (final f in archive.files) {
        if (!f.isFile || !f.name.startsWith('photos/')) continue;
        final name = f.name.substring(7);
        if (name.isEmpty || name.contains('/') || name.contains('..')) continue;
        File('${staging.path}/$name').writeAsBytesSync(f.readBytes()!);
      }
      final photos = Directory('$dir/photos');
      if (photos.existsSync()) photos.deleteSync(recursive: true);
      staging.renameSync(photos.path);
    });
    await s.replaceWith(json);
    try {
      File(zip).deleteSync();
    } catch (_) {}
  }
}

/// While the diary is open: backs up a little while after a change, and
/// straight away when you leave the app or the diary.
class BackupWatcher extends StatefulWidget {
  const BackupWatcher({super.key, required this.child});

  final Widget child;

  @override
  State<BackupWatcher> createState() => _BackupWatcherState();
}

class _BackupWatcherState extends State<BackupWatcher> {
  DiaryStore? _store;
  Timer? _timer;
  late final AppLifecycleListener _life = AppLifecycleListener(onHide: _now);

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
    if (s != null && Backup.pending(s)) Backup.backUp(s);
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
