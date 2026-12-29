// The valley is an experiment: the diary stays in its tabs until someone
// turns it on, and goes back to them on a phone that can't draw it. (Tests
// have no graphics chip, so they are such a phone.)
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:me_diary/diary/diary_shell.dart';
import 'package:me_diary/diary/model.dart';
import 'package:me_diary/diary/settings_page.dart';
import 'package:me_diary/diary/store.dart';
import 'package:me_diary/diary/valley/on.dart';
import 'package:me_diary/diary/valley/valley_intro.dart';
import 'package:me_diary/diary/write_page.dart';

import 'sample.dart';

void main() {
  late DiaryStore store;
  final nav = GlobalKey<NavigatorState>();

  setUpAll(() async {
    for (final (family, files) in [
      ('Inter', ['Inter-Regular', 'Inter-Medium', 'Inter-SemiBold']),
      ('Literata', ['Literata-Regular']),
    ]) {
      final l = FontLoader(family);
      for (final f in files) {
        l.addFont(rootBundle.load('assets/fonts/$f.ttf'));
      }
      await l.load();
    }
  });

  setUp(() {
    ValleyGate.starter = () async => throw UnsupportedError('no Impeller');
    ValleyGate.state.value = ValleyState.off;
  });
  tearDown(() => ValleyGate.starter = null);

  Future<void> app(WidgetTester t, {bool on = false}) async {
    t.view.physicalSize = const Size(390 * 3, 844 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    store = (await t.runAsync(sampleStore))!;
    if (on) store.setSetting(valleyKey, true);
    await t.pumpWidget(DiaryScope(store: store, child: MaterialApp(navigatorKey: nav, home: const SizedBox())));
    nav.currentState!.push(DiaryShell.route());
    await t.pumpAndSettle();
  }

  testWidgets('off to begin with: the tabs, and no big-day button', (t) async {
    await app(t);
    expect(find.text('Browse'), findsOneWidget);
    expect(ValleyGate.state.value, ValleyState.off);
    nav.currentState!.push(WritePage.route());
    await t.pumpAndSettle();
    expect(find.bySemanticsLabel('A big day'), findsNothing);
    expect(find.text('Done'), findsOneWidget);
  });

  testWidgets('on, but this phone can’t draw it: the tabs, and Settings says why', (t) async {
    await app(t, on: true);
    expect(find.text('Browse'), findsOneWidget);
    nav.currentState!.push(SettingsPage.route());
    await t.pumpAndSettle();
    // Right at the top, with 2D as what you have.
    expect(find.textContaining('This phone can’t draw 3D'), findsOneWidget);
    expect(find.text('Try it again'), findsOneWidget);
    expect(find.text('Light'), findsNothing);
    expect(t.getSemantics(find.text('2D')), isSemantics(isChecked: true, hasTapAction: true));
    // Off again: nothing of it is left in the diary's settings.
    await t.tap(find.text('2D'));
    await t.pumpAndSettle();
    expect(store.settings.containsKey(valleyKey), isFalse);
    expect(store.settings.containsKey(valleySeenKey), isFalse);
    expect(find.textContaining('This phone can’t draw 3D'), findsNothing);
  });

  testWidgets('picking 3D shows the introduction first; a phone that can’t is told so', (t) async {
    await app(t);
    nav.currentState!.push(SettingsPage.route());
    await t.pumpAndSettle();
    expect(t.getSemantics(find.text('2D')), isSemantics(isChecked: true));
    expect(t.getSemantics(find.text('3D')), isSemantics(isChecked: false));
    await t.tap(find.text('3D'));
    await t.pumpAndSettle();
    expect(find.byType(ValleyIntro), findsOneWidget);
    expect(find.text('Not on this phone, sorry'), findsOneWidget);
    await t.tap(find.text('Back to settings'));
    await t.pumpAndSettle();
    expect(store.settings.containsKey(valleyKey), isFalse);
  });

  testWidgets('someone who has been there before picks 3D in one tap', (t) async {
    await app(t);
    store.setSetting(valleySeenKey, true);
    nav.currentState!.push(SettingsPage.route());
    await t.pumpAndSettle();
    await t.tap(find.text('3D'));
    await t.pumpAndSettle();
    expect(find.byType(ValleyIntro), findsNothing);
    expect(store.settings[valleyKey], isTrue);
  });

  testWidgets('writing over the plot: it hears what you choose, and planting keeps the entry', (t) async {
    await app(t);
    final plot = Plot();
    var told = 0;
    plot.addListener(() => told++);
    nav.currentState!.push(WritePage.route(plot: plot, date: const FuzzyDate.year(2014)));
    await t.pumpAndSettle();
    expect(find.text('2014'), findsOneWidget);
    // Down by the keyboard, not up in the corner.
    expect(t.getCenter(find.text('Plant it')).dy, greaterThan(700));
    await t.enterText(find.byType(TextField).first, 'We built a treehouse.');
    await t.pump(const Duration(seconds: 1));
    expect(plot.entryId, plot.id);
    store.setSetting(valleyKey, true);
    await t.tap(find.text('Plant it'));
    await t.pumpAndSettle();
    expect(store.entry(plot.id)!.date, const FuzzyDate.year(2014));
    expect(told, 0); // no feeling or big day yet: nothing new to show
  });

  test('a big day survives saving, and an unknown one from a later version is just a day', () {
    final e = Entry(id: 'a', date: const FuzzyDate.year(2020), written: DateTime(2020), text: 'Sami was born. We cried.')..big = Big.tree;
    expect(Entry.fromJson(e.toJson()).big, Big.tree);
    expect(Entry.fromJson({...e.toJson(), 'big': 'castle'}).big, isNull);
    expect(e.short, 'Sami was born');
  });
}
