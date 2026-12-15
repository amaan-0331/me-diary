// A new entry's weather and place (here.dart), with the phone's side
// (Here.kt, "me/here") and Open-Meteo stood in for.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:me_diary/diary/here.dart';
import 'package:me_diary/diary/model.dart';
import 'package:me_diary/diary/quick_note.dart';
import 'package:me_diary/diary/store.dart';
import 'package:me_diary/diary/widgets.dart';
import 'package:me_diary/diary/write_page.dart';

import 'sample.dart';

/// The real fonts: the test font is wider, and the write page's bar overflows with it.
Future<void> _fonts() async {
  Future<void> load(String family, List<String> files) async {
    final l = FontLoader(family);
    for (final f in files) {
      l.addFont(rootBundle.load(f));
    }
    await l.load();
  }

  await load('Inter', ['assets/fonts/Inter-Regular.ttf', 'assets/fonts/Inter-Medium.ttf', 'assets/fonts/Inter-SemiBold.ttf']);
  await load('Literata', ['assets/fonts/Literata-Regular.ttf', 'assets/fonts/Literata-Medium.ttf', 'assets/fonts/Literata-Italic.ttf']);
  await load('packages/fluentui_system_icons/FluentSystemIcons-Regular', ['packages/fluentui_system_icons/fonts/FluentSystemIcons-Regular.ttf']);
  await load('packages/fluentui_system_icons/FluentSystemIcons-Filled', ['packages/fluentui_system_icons/fonts/FluentSystemIcons-Filled.ttf']);
}

void main() {
  setUpAll(_fonts);

  test('Open-Meteo readings become the diary’s weather', () {
    expect(conditionOfWmo(0), 'clear');
    expect(conditionOfWmo(2), 'partly');
    expect(conditionOfWmo(3), 'cloudy');
    expect(conditionOfWmo(45), 'fog');
    expect(conditionOfWmo(53), 'rain');
    expect(conditionOfWmo(81), 'rain');
    expect(conditionOfWmo(73), 'snow');
    expect(conditionOfWmo(86), 'snow');
    expect(conditionOfWmo(95), 'storm');
    expect(conditionOfWmo(1234), 'cloudy');

    final w = weatherFromOpenMeteo({
      'current': {'time': '2026-12-09T10:00', 'temperature_2m': 24.4, 'weather_code': 2},
    })!;
    expect(w.label(), '24° · Partly cloudy');
    expect(weatherFromOpenMeteo({'current': {'temperature_2m': null, 'weather_code': 2}}), isNull);
    expect(weatherFromOpenMeteo({'error': true, 'reason': 'Latitude must be in range'}), isNull);
    expect(weatherFromOpenMeteo('nonsense'), isNull);
  });

  group('a new entry', () {
    late DiaryStore store;
    final nav = GlobalKey<NavigatorState>();
    late List<MethodCall> calls;

    /// The phone: where you are (or null: no permission or no location),
    /// and the city's name there.
    void phone(WidgetTester t, {bool located = true, String? city = 'Dubai', Duration delay = Duration.zero}) {
      calls = [];
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('me/here'), (call) async {
        calls.add(call);
        await Future<void>.delayed(delay);
        return switch (call.method) {
          'where' => located ? {'lat': 25.2048, 'lon': 55.2708} : null,
          'placeName' => city,
          _ => null,
        };
      });
      Here.weatherSource = (lat, lon) async => const EntryWeather(tempC: 24.4, condition: 'partly');
      addTearDown(() {
        t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('me/here'), null);
        Here.weatherSource = Here.weatherAt;
      });
    }

    Future<void> app(WidgetTester t) async {
      t.view.physicalSize = const Size(390 * 3, 844 * 3);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      store = (await t.runAsync(sampleStore))!;
      await t.pumpWidget(DiaryScope(
        store: store,
        child: MaterialApp(navigatorKey: nav, home: const SizedBox()),
      ));
    }

    Future<void> write(WidgetTester t, {String? entryId, WriteStart start = WriteStart.text}) async {
      nav.currentState!.push(WritePage.route(entryId: entryId, start: start));
      await t.pump();
      await t.pump(const Duration(milliseconds: 600));
    }

    Future<void> leave(WidgetTester t) async {
      nav.currentState!.pop();
      await t.pumpAndSettle();
    }

    testWidgets('gets the weather and place where you are, and keeps them', (t) async {
      phone(t);
      await app(t);
      await write(t);
      expect(calls.first.arguments, {'ask': true}, reason: 'a plain new entry may ask for the permission');
      expect(find.text('24° · Partly cloudy'), findsOneWidget);
      expect(find.text('Dubai'), findsOneWidget);

      // Android's permission dialog took the keyboard away; back in Me, it comes back.
      t.testTextInput.hide();
      expect(t.testTextInput.isVisible, isFalse);
      // Not awaited: it waits for a frame, which comes with the pump.
      t.binding.defaultBinaryMessenger.handlePlatformMessage(
        'me/here',
        const StandardMethodCodec().encodeMethodCall(const MethodCall('back')),
        (_) {},
      );
      await t.pump();
      await t.pump();
      expect(t.testTextInput.isVisible, isTrue);
      // Up on screen: no more tries.
      t.view.viewInsets = const FakeViewPadding(bottom: 300 * 3);
      await t.pump(const Duration(milliseconds: 700));
      t.view.resetViewInsets();

      await t.enterText(find.byType(TextField).first, 'Coffee by the creek.');
      await t.pump(const Duration(seconds: 1));
      final e = store.entries.firstWhere((e) => e.text == 'Coffee by the creek.');
      expect(e.weather!.label(), '24° · Partly cloudy');
      expect(e.place, 'Dubai');
      await leave(t);
    });

    testWidgets('works without the permission, a location or a city name', (t) async {
      phone(t, located: false);
      await app(t);
      await write(t);
      expect(find.text('24° · Partly cloudy'), findsNothing);
      expect(find.text('Dubai'), findsNothing);
      expect(find.text('What stayed with you today?'), findsOneWidget);
      await leave(t);

      phone(t, city: null);
      await write(t);
      expect(find.text('24° · Partly cloudy'), findsOneWidget, reason: 'the weather without a place');
      await leave(t);

      // No phone at all (as in the other tests).
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('me/here'), null);
      await write(t);
      expect(find.text('What stayed with you today?'), findsOneWidget);
      await leave(t);
    });

    testWidgets('what you set or removed first stays that way', (t) async {
      phone(t, delay: const Duration(seconds: 2));
      await app(t);
      await write(t);
      // You set the place before the phone knew where you are.
      await t.tap(find.bySemanticsLabel('Place'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 600));
      await t.enterText(find.widgetWithText(TextField, 'Nana’s house, the coast, home…'), 'Kite Beach');
      await t.pump();
      await t.tap(find.text('Set place'));
      await t.pump();
      await t.pump(const Duration(seconds: 5));
      expect(find.widgetWithText(InfoChip, 'Kite Beach'), findsOneWidget);
      expect(find.widgetWithText(InfoChip, 'Dubai'), findsNothing);
      expect(find.text('Dubai'), findsNothing);
      expect(find.text('24° · Partly cloudy'), findsOneWidget);

      // Removed, it stays removed.
      await t.tap(find.bySemanticsLabel('Remove 24° · Partly cloudy'));
      await t.pump();
      expect(find.text('24° · Partly cloudy'), findsNothing);
      await leave(t);
    });

    testWidgets('moved to another day, it loses where you are now', (t) async {
      phone(t);
      await app(t);
      await write(t);
      expect(find.text('Dubai'), findsOneWidget);
      await t.tap(find.byIcon(FluentIcons.chevron_down_16_regular));
      await t.pump();
      await t.pump(const Duration(milliseconds: 600));
      // Any earlier day of this month (on the 1st, there's none to pick).
      if (DateTime.now().day == 1) return leave(t);
      await t.ensureVisible(find.text('1').last);
      await t.tap(find.text('1').last);
      await t.pump();
      await t.ensureVisible(find.text('Set date'));
      await t.tap(find.text('Set date'));
      await t.pump(const Duration(milliseconds: 600));
      expect(find.textContaining('Today'), findsNothing);
      expect(find.text('Dubai'), findsNothing);
      expect(find.text('24° · Partly cloudy'), findsNothing);
      await leave(t);
    });

    testWidgets('an old memory or an entry you change doesn’t look', (t) async {
      phone(t);
      await app(t);
      await write(t, start: WriteStart.memory);
      await t.pumpAndSettle();
      expect(calls, isEmpty);
      await leave(t);
      await leave(t);

      await write(t, entryId: store.entries.first.id);
      expect(calls, isEmpty);
      await leave(t);

      // Starting from a photo or someone opens a picker straight away: no permission dialog over it.
      await write(t, start: WriteStart.someone);
      expect(calls.first.arguments, {'ask': false});
    });

    testWidgets('the quick note shows the weather beside the time, and the place', (t) async {
      phone(t);
      await app(t);
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('me/quick'), (call) async => null);
      addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('me/quick'), null));
      nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => const QuickNotePage()));
      await t.pump();
      await t.pump(const Duration(milliseconds: 600));
      expect(calls.first.arguments, {'ask': true});
      expect(find.textContaining('· 24° · Partly cloudy'), findsOneWidget);
      expect(find.text('Dubai'), findsOneWidget);
    });

    testWidgets('the quick note suggests who and when too', (t) async {
      phone(t);
      await app(t);
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('me/quick'), (call) async => null);
      addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('me/quick'), null));
      final shot = GlobalKey();
      nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => RepaintBoundary(key: shot, child: const QuickNotePage())));
      await t.pump();
      await t.pump(const Duration(milliseconds: 600));
      await t.enterText(find.byType(TextField), 'Yesterday my sister came by with Zara');
      await t.pump(const Duration(milliseconds: 400));
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('Aisha'), findsOneWidget);
      expect(find.text('Zara'), findsOneWidget);
      expect(find.byIcon(FluentIcons.calendar_ltr_20_regular), findsOneWidget);
      final out = Platform.environment['SHOTS'];
      if (out != null) {
        await t.runAsync(() async {
          final b = shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final png = await (await b.toImage(pixelRatio: 2)).toByteData(format: ui.ImageByteFormat.png);
          File('$out/quick-note-suggestions.png').writeAsBytesSync(png!.buffer.asUint8List());
        });
      }

      // Another day: no time, and today's weather and place go with it.
      await t.tap(find.byIcon(FluentIcons.calendar_ltr_20_regular));
      await t.tap(find.text('Aisha'));
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('Yesterday'), findsOneWidget);
      expect(find.textContaining('Partly cloudy'), findsNothing);
      expect(find.text('Dubai'), findsNothing);
      expect(find.widgetWithText(PersonChip, 'Aisha'), findsOneWidget);
      expect(find.byIcon(FluentIcons.calendar_ltr_20_regular), findsNothing);
    });
  });
}
