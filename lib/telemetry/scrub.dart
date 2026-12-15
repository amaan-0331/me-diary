import 'package:sentry_flutter/sentry_flutter.dart';

/// What reports may carry, enforced in one place before anything leaves the
/// phone: never the diary's words, names, places or photos.
///
/// The app never puts those in a report on purpose. These catch them where
/// they could slip in by accident: an error message that quotes what it
/// was reading (a FormatException shows the text it choked on), a link with
/// a location in it, a breadcrumb from a tap on an entry.

/// Kinds of breadcrumb that are only ever about the app, never what's in it.
const _keptCrumbs = {
  'navigation',
  'app.lifecycle',
  'ui.lifecycle',
  'ui.hitch',
  'device.event',
  'device.orientation',
  'system',
  'ai',
  'net',
  'diary',
  'memory',
  'sentry.event',
  'sentry.transaction',
};

/// An error message, made safe: its first line (Dart's FormatException puts
/// the text it was reading on the lines after), no query strings (the
/// weather's link has a rough location), no long quoted text, and short.
String cleanText(String s) {
  var t = s.split('\n').first;
  t = t.replaceAll(
    RegExp(
      r'\?[^\s,;)\]}'
      "'"
      r'"]*',
    ),
    '?…',
  );
  t = t.replaceAllMapped(RegExp(r'''(["'])([^"']{24,})\1'''), (m) => '${m[1]}…${m[1]}');
  return t.length > 240 ? '${t.substring(0, 240)}…' : t;
}

/// Breadcrumbs: only the app's own kinds, with their text cleaned. Taps,
/// console lines and web requests are dropped (they're off anyway).
Breadcrumb? cleanBreadcrumb(Breadcrumb? b, Hint _) {
  if (b == null) return null;
  if (!_keptCrumbs.contains(b.category) && b.type != 'navigation') return null;
  if (b.message != null) b.message = cleanText(b.message!);
  b.data = _cleanData(b.data);
  return b;
}

Map<String, dynamic>? _cleanData(Map<String, dynamic>? data) {
  if (data == null) return null;
  return {
    for (final MapEntry(:key, :value) in data.entries)
      if (!key.contains('argument'))
        key: switch (value) {
          String s => cleanText(s),
          num() || bool() || null => value,
          _ => cleanText('$value'),
        },
  };
}

/// Errors: messages cleaned, nothing about the person (the report ID is the
/// only "who"), no request data.
SentryEvent? cleanEvent(SentryEvent event, Hint _) {
  for (final e in event.exceptions ?? const <SentryException>[]) {
    if (e.value != null) e.value = cleanText(e.value!);
  }
  final m = event.message;
  if (m != null) {
    event.message = SentryMessage(cleanText(m.formatted), template: m.template == null ? null : cleanText(m.template!));
  }
  event.breadcrumbs = [for (final b in event.breadcrumbs ?? const <Breadcrumb>[]) ?cleanBreadcrumb(b, Hint())];
  event.request = null;
  final user = event.user;
  if (user != null) event.user = SentryUser(id: user.id);
  return event;
}

/// Screen and AI timings: their breadcrumbs cleaned, route data dropped.
SentryTransaction? cleanTransaction(SentryTransaction t, Hint _) {
  t.breadcrumbs = [for (final b in t.breadcrumbs ?? const <Breadcrumb>[]) ?cleanBreadcrumb(b, Hint())];
  t.request = null;
  final user = t.user;
  if (user != null) t.user = SentryUser(id: user.id);
  return t;
}
