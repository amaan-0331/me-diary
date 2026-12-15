import 'package:flutter_test/flutter_test.dart';
import 'package:me_diary/telemetry/scrub.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

void main() {
  group('cleanText', () {
    test('a FormatException keeps its first line, not the diary text it was reading', () {
      final e = const FormatException('Unexpected character', '{"entries":[{"text":"Dinner with Sara at the lake"}]}', 14);
      final out = cleanText('$e');
      expect(out, startsWith('FormatException: Unexpected character'));
      expect(out, isNot(contains('Sara')));
      expect(out, isNot(contains('lake')));
    });

    test('no query strings: the weather link has a rough location', () {
      final out = cleanText('HttpException: HTTP 500, uri = https://api.open-meteo.com/v1/forecast?latitude=51.51&longitude=-0.13&current=x');
      expect(out, contains('api.open-meteo.com/v1/forecast?…'));
      expect(out, isNot(contains('51.51')));
    });

    test('long quoted text goes, short quoted words stay', () {
      expect(cleanText("Bad state: 'This was a hard day at work, I miss Mum'"), "Bad state: '…'");
      expect(cleanText("Unknown feeling 'calm'"), "Unknown feeling 'calm'");
    });

    test('short, at most', () {
      expect(cleanText('x' * 1000).length, lessThanOrEqualTo(241));
    });
  });

  group('cleanBreadcrumb', () {
    test('taps, console lines and web requests are dropped', () {
      for (final c in ['ui.click', 'console', 'http', 'xhr']) {
        expect(
          cleanBreadcrumb(Breadcrumb(category: c, message: 'Dinner with Sara'), Hint()),
          isNull,
          reason: c,
        );
      }
    });

    test('navigation stays, without route arguments', () {
      final b = cleanBreadcrumb(Breadcrumb(type: 'navigation', category: 'navigation', data: {'from': '/diary', 'to': '/diary/entry', 'to_arguments': 'Sara'}), Hint())!;
      expect(b.data, {'from': '/diary', 'to': '/diary/entry'});
    });
  });

  test('an error report: cleaned messages, no request, only the report ID as who', () {
    final event = SentryEvent(
      exceptions: [SentryException(type: 'FormatException', value: 'Unexpected character\n{"text":"a secret"}')],
      message: SentryMessage('Could not read "the whole entry text goes here, really long"'),
      user: SentryUser(id: 'ab12cd34', username: 'Amaan', email: 'x@y.z', ipAddress: '1.2.3.4'),
      request: SentryRequest(url: 'https://example.com?q=1'),
      breadcrumbs: [Breadcrumb(category: 'ui.click', message: 'Tapped Sara')],
    );
    final out = cleanEvent(event, Hint())!;
    expect(out.exceptions!.single.value, 'Unexpected character');
    expect(out.message!.formatted, 'Could not read "…"');
    expect(out.user!.id, 'ab12cd34');
    expect(out.user!.username, isNull);
    expect(out.user!.email, isNull);
    expect(out.user!.ipAddress, isNull);
    expect(out.request, isNull);
    expect(out.breadcrumbs, isEmpty);
  });
}
