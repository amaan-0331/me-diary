import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../../telemetry/telemetry.dart';
import 'talk_engine.dart';

/// A file a model needs, and how to tell it's the right one.
class ModelFile {
  const ModelFile(this.name, this.url, this.bytes, this.sha256);

  final String name;
  final String url;
  final int bytes;
  final String sha256;
}

/// Files at least this big come over several connections at once: one
/// connection is often held to a few MB a second, by the network or the
/// server, well under what the phone's line can take.
const parallelFrom = 64 << 20;

/// How many at once, and the pieces they take in turn (a slow connection
/// then only holds up one piece).
const _connections = 4;
const _piece = 32 << 20;

/// One file into [out], carrying on a part already fetched (`out.part`) and
/// checking it once whole: false if [cancelled] said stop meanwhile.
///
/// Redirects are followed here rather than by the client, so the Range goes
/// with them: Hugging Face sends its files from a CDN.
Future<bool> fetchModelFile(
  HttpClient http,
  ModelFile f,
  File out, {
  required void Function(int have) onBytes,
  required bool Function() cancelled,
  int connections = _connections,
  int piece = _piece,
  int parallelAt = parallelFrom,
}) async {
  final part = File('${out.path}.part');
  bool got;
  if (f.bytes >= parallelAt && connections > 1) {
    try {
      got = await _parallel(http, f, part, onBytes: onBytes, cancelled: cancelled, connections: connections, piece: piece);
    } on _NoRanges {
      // The server sends only whole files: one connection, from the start.
      await _Plan.clear(part);
      got = await _single(http, f, part, onBytes: onBytes, cancelled: cancelled);
    }
  } else {
    got = await _single(http, f, part, onBytes: onBytes, cancelled: cancelled);
  }
  if (!got) return false;
  final sum = await fileSha256(part.path);
  if (sum != f.sha256) {
    await _Plan.clear(part);
    throw HttpException('${f.name} did not check out', uri: Uri.parse(f.url));
  }
  await part.rename(out.path);
  await _Plan.clear(part, keepPart: true);
  return true;
}

/// The file's SHA-256: by the phone itself where it can (a few seconds for a
/// model), else here, off the main isolate.
Future<String> fileSha256(String path) async {
  try {
    final native = await TalkEngine.sha256(path);
    if (native != null) return native;
  } catch (_) {
    // Fall back to Dart's.
  }
  return Isolate.run(() => _sha256(path));
}

Future<String> _sha256(String path) async => (await sha256.bind(File(path).openRead()).first).toString();

/// GET [url] for [range] (null: the whole file), following redirects.
Future<HttpClientResponse> _get(HttpClient http, String url, String? range) async {
  var at = Uri.parse(url);
  for (var hops = 0; ; hops++) {
    final req = await http.getUrl(at);
    req.followRedirects = false;
    if (range != null) req.headers.set(HttpHeaders.rangeHeader, range);
    final res = await req.close();
    final to = res.headers.value(HttpHeaders.locationHeader);
    if (res.isRedirect && to != null && hops < 5) {
      await res.drain<void>();
      at = at.resolve(to);
      continue;
    }
    return res;
  }
}

/// One connection, appending to the part.
Future<bool> _single(HttpClient http, ModelFile f, File part, {required void Function(int have) onBytes, required bool Function() cancelled}) async {
  var have = part.existsSync() ? part.lengthSync() : 0;
  if (have >= f.bytes) {
    await part.delete();
    have = 0;
  }
  final res = await _get(http, f.url, have > 0 ? 'bytes=$have-' : null);
  if (res.statusCode == HttpStatus.ok) {
    // The whole file again: start over.
    have = 0;
  } else if (res.statusCode != HttpStatus.partialContent) {
    await res.drain<void>().catchError((_) {});
    throw HttpException('HTTP ${res.statusCode}', uri: Uri.parse(f.url));
  }
  final sink = part.openWrite(mode: have > 0 ? FileMode.append : FileMode.write);
  try {
    // A connection that goes quiet is a dropped one: stop, to carry on later.
    await for (final chunk in res.timeout(const Duration(seconds: 30))) {
      if (cancelled()) return false;
      sink.add(chunk);
      have += chunk.length;
      onBytes(have);
    }
  } finally {
    await sink.close();
  }
  if (have != f.bytes) throw HttpException('Got $have of ${f.bytes} bytes', uri: Uri.parse(f.url));
  return true;
}

class _NoRanges implements Exception {}

/// The pieces of a file coming over several connections, and how much of
/// each is safely on disk: kept beside the part (`.part.plan`) so a stopped
/// download carries on where each piece was.
class _Plan {
  _Plan(this.bytes, this.pieces);

  final int bytes;

  /// [start, end, have] each.
  final List<List<int>> pieces;

  int get have => pieces.fold(0, (a, p) => a + p[2]);

  static File fileFor(File part) => File('${part.path}.plan');

  static Future<void> clear(File part, {bool keepPart = false}) async {
    for (final f in [if (!keepPart) part, fileFor(part)]) {
      if (f.existsSync()) await f.delete();
    }
  }

  /// The plan for [part]: as saved, or a new one. A part from a download on
  /// one connection (app 0.5.0) is kept as the first piece, done.
  static _Plan read(File part, int bytes, int piece) {
    final file = fileFor(part);
    if (file.existsSync() && part.existsSync()) {
      try {
        final j = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
        final pieces = [
          for (final p in j['pieces'] as List) [for (final n in p as List) (n as num).toInt()],
        ];
        if (j['bytes'] == bytes && pieces.isNotEmpty) return _Plan(bytes, pieces);
      } catch (_) {
        // Start again below.
      }
    }
    var done = part.existsSync() && !file.existsSync() ? part.lengthSync() : 0;
    if (done >= bytes) done = 0;
    final pieces = <List<int>>[
      if (done > 0) [0, done, done],
    ];
    for (var at = done; at < bytes; at += piece) {
      pieces.add([at, math.min(at + piece, bytes), 0]);
    }
    return _Plan(bytes, pieces);
  }

  Future<void> save(File part) async {
    final tmp = File('${fileFor(part).path}.tmp');
    await tmp.writeAsString(jsonEncode({'bytes': bytes, 'pieces': pieces}), flush: true);
    await tmp.rename(fileFor(part).path);
  }
}

/// Several connections, each taking the next unfinished piece and writing it
/// in place.
Future<bool> _parallel(
  HttpClient http,
  ModelFile f,
  File part, {
  required void Function(int have) onBytes,
  required bool Function() cancelled,
  required int connections,
  required int piece,
}) async {
  final plan = _Plan.read(part, f.bytes, piece);
  // The part as long as the file, so each piece can be written where it goes.
  final raf = await part.open(mode: FileMode.append);
  try {
    if (await raf.length() != f.bytes) await raf.truncate(f.bytes);
  } finally {
    await raf.close();
  }
  await plan.save(part);
  onBytes(plan.have);

  var next = 0;
  var stop = false;
  Object? failure;
  StackTrace? failureStack;
  var saving = Future<void>.value();
  var lastSave = DateTime.now();
  void saveSoon({bool now = false}) {
    if (!now && DateTime.now().difference(lastSave) < const Duration(seconds: 2)) return;
    lastSave = DateTime.now();
    saving = saving.then((_) => plan.save(part)).catchError((_) {});
  }

  Future<void> worker() async {
    final file = await part.open(mode: FileMode.append);
    try {
      while (!stop) {
        if (cancelled()) {
          stop = true;
          break;
        }
        // The next piece nobody has and that isn't done.
        List<int>? p;
        while (next < plan.pieces.length) {
          final c = plan.pieces[next++];
          if (c[2] < c[1] - c[0]) {
            p = c;
            break;
          }
        }
        if (p == null) break;
        for (var attempt = 0; ; attempt++) {
          try {
            await _fetchPiece(
              http,
              f,
              file,
              p,
              cancelled: () => stop || cancelled(),
              onFlushed: () {
                onBytes(plan.have);
                saveSoon();
              },
            );
            break;
          } on _NoRanges {
            rethrow;
          } catch (e) {
            if (stop || cancelled() || attempt == 2) rethrow;
            // A dropped connection: try this piece again shortly.
            await Future<void>.delayed(Duration(seconds: 1 + attempt * 2));
          }
        }
      }
    } catch (e, st) {
      if (!stop) {
        stop = true;
        failure = e;
        failureStack = st;
      }
    } finally {
      await file.close();
    }
  }

  await Future.wait([for (var i = 0; i < connections; i++) worker()]);
  saveSoon(now: true);
  await saving;
  if (failure != null) Error.throwWithStackTrace(failure!, failureStack!);
  if (cancelled() || plan.have != f.bytes) return false;
  return true;
}

/// One piece over one connection, from where it got to: written in place
/// every MB or so, and [onFlushed] once it's on disk.
Future<void> _fetchPiece(
  HttpClient http,
  ModelFile f,
  RandomAccessFile file,
  List<int> p, {
  required bool Function() cancelled,
  required void Function() onFlushed,
}) async {
  final from = p[0] + p[2];
  final res = await _get(http, f.url, 'bytes=$from-${p[1] - 1}');
  if (res.statusCode == HttpStatus.ok) {
    await res.drain<void>().catchError((_) {});
    throw _NoRanges();
  }
  if (res.statusCode != HttpStatus.partialContent) {
    await res.drain<void>().catchError((_) {});
    throw HttpException('HTTP ${res.statusCode}', uri: Uri.parse(f.url));
  }
  final buf = BytesBuilder(copy: false);
  Future<void> flush() async {
    if (buf.isEmpty) return;
    final bytes = buf.takeBytes();
    await file.setPosition(p[0] + p[2]);
    await file.writeFrom(bytes);
    p[2] += bytes.length;
    onFlushed();
  }

  try {
    // A connection that goes quiet is a dropped one.
    await for (final chunk in res.timeout(const Duration(seconds: 30))) {
      if (cancelled()) break;
      final room = p[1] - p[0] - p[2] - buf.length;
      buf.add(chunk.length > room ? Uint8List.sublistView(chunk is Uint8List ? chunk : Uint8List.fromList(chunk), 0, room) : chunk);
      if (buf.length >= 1 << 20) await flush();
      if (p[2] + buf.length >= p[1] - p[0]) break;
    }
  } finally {
    await flush();
  }
  if (!cancelled() && p[2] < p[1] - p[0]) throw HttpException('Piece ended early', uri: Uri.parse(f.url));
}

/// A client for model downloads.
HttpClient modelClient() => HttpClient()
  ..connectionTimeout = const Duration(seconds: 20)
  ..maxConnectionsPerHost = _connections + 1
  ..userAgent = 'Me diary';

/// A model download finished: how big, how long, how fast, for the
/// reports and the Health page.
void reportDownload(String model, int bytes, DateTime start) {
  final ms = DateTime.now().difference(start).inMilliseconds;
  final perSecond = ms > 0 ? bytes * 1000 / ms : null;
  Telemetry.record(
    'Download: $model',
    'download.model',
    start: start,
    tags: {'model': model},
    ms: {'took': ms},
    bytes: {'size': bytes, 'per_second': perSecond},
    summary: '${(bytes / (1 << 20)).round()} MB in ${(ms / 1000).round()} s${perSecond == null ? '' : ' · ${(perSecond / (1 << 20)).toStringAsFixed(1)} MB/s'}',
  );
}
