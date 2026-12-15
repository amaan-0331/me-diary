import 'package:flutter_test/flutter_test.dart';
import 'package:me_diary/telemetry/telemetry.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

/// Keeps what reaches Sentry.
class _Transport implements Transport {
  final sent = <SentryEnvelope>[];

  @override
  Future<SentryId?> send(SentryEnvelope envelope) async {
    sent.add(envelope);
    return SentryId.newId();
  }

  List<String> get types => [
    for (final e in sent)
      for (final i in e.items) i.header.type,
  ];
}

void main() {
  late _Transport transport;

  setUp(() async {
    transport = _Transport();
    await Sentry.init((o) {
      o.dsn = 'https://key@o1.ingest.sentry.io/1';
      o.transport = transport;
      Telemetry.configure(o);
    });
  });

  tearDown(Sentry.close);

  // Sentry 10.8 began in "streaming" mode, where startTransaction quietly did
  // nothing: no AI, diary or tab timings reached Sentry. This keeps them.
  test('timings like the app makes are sent', () async {
    final start = DateTime.now().subtract(const Duration(milliseconds: 300)).toUtc();
    final t = Sentry.startTransaction('Talk: reply', 'ai.talk.reply', startTimestamp: start, bindToScope: false);
    t.setMeasurement('tokens_per_second', 21.5);
    await t.finish(endTimestamp: DateTime.now().toUtc());

    final tab = Sentry.startTransaction('/diary/life', 'ui.load', bindToScope: false, autoFinishAfter: const Duration(milliseconds: 50), trimEnd: true);
    await tab.startChild('ui.load.initial_display').finish();
    await Future<void>.delayed(const Duration(milliseconds: 150));

    expect(transport.types.where((t) => t == 'transaction'), hasLength(2));
  });
}
