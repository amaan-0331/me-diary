import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';

/// A file a model needs, and how to tell it's the right one.
class ModelFile {
  const ModelFile(this.name, this.url, this.bytes, this.sha256);

  final String name;
  final String url;
  final int bytes;
  final String sha256;
}

/// One file into [out], carrying on a part already fetched (`out.part`) and
/// checking it once whole: false if [cancelled] said stop meanwhile.
///
/// Redirects are followed here rather than by the client, so the part's
/// Range goes with them: Hugging Face sends its files from a CDN.
Future<bool> fetchModelFile(HttpClient http, ModelFile f, File out, {required void Function(int have) onBytes, required bool Function() cancelled}) async {
  final part = File('${out.path}.part');
  var have = part.existsSync() ? part.lengthSync() : 0;
  if (have >= f.bytes) {
    await part.delete();
    have = 0;
  }
  var url = Uri.parse(f.url);
  late HttpClientResponse res;
  for (var hops = 0; ; hops++) {
    final req = await http.getUrl(url);
    req.followRedirects = false;
    if (have > 0) req.headers.set(HttpHeaders.rangeHeader, 'bytes=$have-');
    res = await req.close();
    final to = res.headers.value(HttpHeaders.locationHeader);
    if (res.isRedirect && to != null && hops < 5) {
      await res.drain<void>();
      url = url.resolve(to);
      continue;
    }
    break;
  }
  if (res.statusCode == HttpStatus.ok) {
    // The whole file again: start over.
    have = 0;
  } else if (res.statusCode != HttpStatus.partialContent) {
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
  final path = part.path;
  final sum = await Isolate.run(() => _sha256(path));
  if (sum != f.sha256) {
    await part.delete();
    throw HttpException('${f.name} did not check out', uri: Uri.parse(f.url));
  }
  await part.rename(out.path);
  return true;
}

Future<String> _sha256(String path) async => (await sha256.bind(File(path).openRead()).first).toString();

/// A client for model downloads.
HttpClient modelClient() => HttpClient()
  ..connectionTimeout = const Duration(seconds: 20)
  ..userAgent = 'Me diary';
