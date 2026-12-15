import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../telemetry/telemetry.dart';
import 'model.dart';

/// The weather and place right now, for a new entry: roughly where you are
/// (Here.kt, coarse and only while Me is open), the weather there from
/// Open-Meteo, and the neighbourhood's name (or the city's) from the phone.
///
/// Everything here is optional: without the permission, a location, a
/// connection or a geocoder, the entry just doesn't get that part.
class Here {
  static const _channel = MethodChannel('me/here');

  /// Where you are and the weather there; null parts it couldn't find.
  /// [ask] lets Android ask for the permission if Me doesn't have it yet
  /// (and wasn't told no before).
  static Future<({EntryWeather? weather, String? place})> now({bool ask = false}) async {
    _channel.setMethodCallHandler(_onCall);
    try {
      final at = await _channel.invokeMapMethod<String, Object?>('where', {'ask': ask});
      if (at == null) return (weather: null, place: null);
      final lat = (at['lat'] as num).toDouble(), lon = (at['lon'] as num).toDouble();
      final (weather, place) = await (_quietly(weatherSource(lat, lon)), _quietly(_placeName(lat, lon))).wait;
      return (weather: weather, place: place);
    } catch (_) {
      // No channel (tests), or the phone said no: nothing.
      return (weather: null, place: null);
    }
  }

  /// Android's permission dialog closed the keyboard: open it again for
  /// the text you were writing in. Android sometimes drops the request while
  /// its dialog is still going away, so try again until the keyboard is up.
  static Future<Object?> _onCall(MethodCall call) async {
    if (call.method != 'back') return null;
    for (var tries = 0; tries < 4; tries++) {
      final f = FocusManager.instance.primaryFocus;
      if (f?.context?.findAncestorStateOfType<EditableTextState>() == null) return null;
      // Focus again from scratch, as a tap on the text would (as the quick note does).
      f!.unfocus();
      await WidgetsBinding.instance.endOfFrame;
      f.requestFocus();
      await Future<void>.delayed(const Duration(milliseconds: 700));
      if (_keyboardUp) return null;
    }
    return null;
  }

  static bool get _keyboardUp => WidgetsBinding.instance.platformDispatcher.views.any((v) => v.viewInsets.bottom > 0);

  /// Where the weather comes from; tests swap it.
  @visibleForTesting
  static Future<EntryWeather?> Function(double lat, double lon) weatherSource = weatherAt;

  static Future<String?> _placeName(double lat, double lon) async {
    final took = Stopwatch()..start();
    var found = false;
    try {
      final name = await _channel.invokeMethod<String>('placeName', {'lat': lat, 'lon': lon});
      found = name != null && name.trim().isNotEmpty;
      return found ? name.trim() : null;
    } finally {
      // Only how long it took and whether there was a name: never the name.
      Telemetry.timing('net.place', took.elapsedMilliseconds, ok: found);
    }
  }

  static Future<T?> _quietly<T>(Future<T?> f) => f.then<T?>((v) => v, onError: (_) => null);

  /// The weather now at a point, from Open-Meteo (free, no key, CC BY 4.0).
  /// Rounded to about a kilometre before it leaves the phone.
  static Future<EntryWeather?> weatherAt(double lat, double lon) async {
    final uri = Uri.https('api.open-meteo.com', '/v1/forecast', {
      'latitude': lat.toStringAsFixed(2),
      'longitude': lon.toStringAsFixed(2),
      'current': 'temperature_2m,weather_code',
    });
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8)
      ..userAgent = 'Me diary';
    final took = Stopwatch()..start();
    var status = 'error';
    try {
      final req = await client.getUrl(uri);
      final res = await req.close().timeout(const Duration(seconds: 10));
      status = '${res.statusCode}';
      if (res.statusCode != 200) return null;
      final body = await res.transform(utf8.decoder).join().timeout(const Duration(seconds: 10));
      return weatherFromOpenMeteo(jsonDecode(body));
    } catch (e) {
      status = e.runtimeType.toString();
      rethrow;
    } finally {
      client.close(force: true);
      // Only how long and how it went: never where.
      Telemetry.timing('net.weather', took.elapsedMilliseconds, tags: {'status': status}, ok: status == '200');
    }
  }
}

/// An Open-Meteo `current` reading as an entry's weather.
EntryWeather? weatherFromOpenMeteo(Object? json) {
  if (json is! Map) return null;
  final current = json['current'];
  if (current is! Map) return null;
  final temp = current['temperature_2m'], code = current['weather_code'];
  if (temp is! num || code is! num) return null;
  return EntryWeather(tempC: temp.toDouble(), condition: conditionOfWmo(code.toInt()));
}

/// A WMO weather code (as Open-Meteo sends it) as one of the diary's seven
/// conditions; the same mapping as AMN's weather widget.
String conditionOfWmo(int code) => switch (code) {
  0 || 1 => 'clear',
  2 => 'partly',
  3 => 'cloudy',
  45 || 48 => 'fog',
  >= 51 && <= 57 || >= 61 && <= 67 || >= 80 && <= 82 => 'rain',
  >= 71 && <= 77 || 85 || 86 => 'snow',
  95 || 96 || 99 => 'storm',
  _ => 'cloudy',
};
