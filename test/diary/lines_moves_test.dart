import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:me_diary/diary/lines/engine.dart';
import 'package:me_diary/diary/lines/lines_page.dart';
import 'package:me_diary/diary/model.dart';
import 'package:me_diary/diary/store.dart';
import 'package:me_diary/diary/theme.dart';

/// Life moves by touch: what a drag, a flick, two taps and the one small
/// control do.
void main() {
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

  final year = DateTime.now().year;

  Future<LinesController> life(WidgetTester t, {double scale = 1, bool alone = false, bool birthday = true}) async {
    t.view
      ..physicalSize = const Size(384 * 2, 760 * 2)
      ..devicePixelRatio = 2;
    addTearDown(t.view.reset);
    final store = DiaryStore.memory();
    if (birthday) store.putPerson(store.you..since = FuzzyDate.year(year - 30));
    final mum = alone ? null : store.addPerson('Mum', group: PersonGroup.family);
    for (final back in [1, 2, 8, 20]) {
      store.putEntry(Entry(id: 'e$back', date: FuzzyDate.year(year - back), written: DateTime.now(), text: 'The one $back years ago', people: [?mum?.id]));
    }
    await t.pumpWidget(DiaryScope(
      store: store,
      child: MaterialApp(
        theme: diaryTheme(),
        home: MediaQuery.withClampedTextScaling(minScaleFactor: scale, maxScaleFactor: scale, child: const Scaffold(body: LinesPage())),
      ),
    ));
    await t.pump(const Duration(milliseconds: 100));
    return t.widget<LinesView>(find.byType(LinesView)).controller;
  }

  Future<void> wait(WidgetTester t, [int frames = 180]) async {
    for (var i = 0; i < frames; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
  }

  const spot = Offset(320, 330);

  testWidgets('one small control, and nothing along the bottom', (t) async {
    final c = await life(t);
    for (final gone in ['Start', 'Memory']) {
      expect(find.text(gone), findsNothing);
    }
    expect(find.bySemanticsLabel('Earlier memory'), findsOneWidget);
    expect(find.bySemanticsLabel('Later memory'), findsOneWidget);
    expect(find.bySemanticsLabel('Play your life back'), findsOneWidget);
    // Nothing to go back to yet.
    expect(find.bySemanticsLabel('Today'), findsNothing);
    final today = c.t;
    await t.tap(find.bySemanticsLabel('Earlier memory'));
    await wait(t, 60);
    final first = c.t;
    expect(first, lessThan(today));
    expect(find.text('The one 1 years ago'), findsOneWidget);
    // Two quick taps are two memories, though the first is still on its way.
    await t.tap(find.bySemanticsLabel('Earlier memory'));
    await t.pump(const Duration(milliseconds: 40));
    await t.tap(find.bySemanticsLabel('Earlier memory'));
    await wait(t, 90);
    expect(find.text('The one 8 years ago'), findsOneWidget);
    await t.tap(find.bySemanticsLabel('Later memory'));
    await wait(t, 90);
    expect(find.text('The one 2 years ago'), findsOneWidget);
    await t.tap(find.text('Today'));
    await wait(t, 90);
    expect(c.t, today);
  });

  testWidgets('a slow drag puts you down on the memory you’re all but at', (t) async {
    final c = await life(t);
    final m = c.data.memories.last.t;
    final g = await t.startGesture(spot);
    for (var i = 0; i < 20; i++) {
      await g.moveBy(Offset(0, (c.room.at(m) - c.at) * c.zoom / 6));
      await t.pump(const Duration(milliseconds: 30));
    }
    await g.moveBy(const Offset(0, -12));
    await t.pump(const Duration(milliseconds: 200));
    expect(c.t, isNot(closeTo(m, .01)));
    await g.up();
    await wait(t, 40);
    expect(c.t, closeTo(m, 1e-9));
  });

  testWidgets('a flick crosses years, stops by itself or under a finger', (t) async {
    final c = await life(t);
    await t.flingFrom(spot, const Offset(0, -160), 1600);
    await wait(t);
    final at = c.t;
    expect(c.data.nowT - at, inInclusiveRange(12, 34));
    await wait(t, 10);
    expect(c.t, at);
    // The other way, and caught.
    await t.flingFrom(spot, const Offset(0, 60), 700);
    await wait(t, 6);
    await t.tapAt(spot);
    await wait(t, 40);
    final caught = c.t;
    await wait(t, 20);
    expect(c.t, caught);
    expect(caught, inExclusiveRange(at, c.data.nowT));
    expect(c.selected.value, isNull);
  });

  testWidgets('two taps: today, then the usual zoom', (t) async {
    final c = await life(t);
    c
      ..goTo(year - 15.0)
      ..setZoom(.6);
    await wait(t, 80);
    Future<void> twice() async {
      await t.tapAt(spot);
      await t.pump(const Duration(milliseconds: 60));
      await t.tapAt(spot);
      await wait(t, 90);
    }

    await twice();
    expect(c.t, c.data.nowT);
    expect(c.zoom, .6, reason: 'your zoom is yours');
    await t.pump(const Duration(seconds: 1));
    await twice();
    expect(c.zoom, 1);
  });

  testWidgets('a memory about someone who’s gone comes when it was, not when they went', (t) async {
    final c = await life(t);
    final store = DiaryScope.read(t.element(find.byType(LinesPage)));
    final nani = store.addPerson('Nani', group: PersonGroup.family, since: FuzzyDate.year(year - 60))
      ..left = Left.passed
      ..leftAt = FuzzyDate.year(year - 9);
    store
      ..putPerson(nani)
      ..putEntry(Entry(id: 'missed', date: FuzzyDate.month(year - 1, 11), written: DateTime.now(), text: 'Missed Nani', people: [nani.id]));
    await wait(t, 5);
    final seen = <String>[];
    for (var i = 0; i < 4; i++) {
      await t.tap(find.bySemanticsLabel('Earlier memory'));
      await wait(t, 90);
      seen.add(c.caption.value!.entryId);
    }
    expect(seen, ['missed', 'e1', 'e2', 'e8']);
    // Its bead is still on her line.
    final m = c.data.memories.firstWhere((m) => m.entryId == 'missed');
    expect(m.t, c.data.byId[nani.id]!.end);
  });

  testWidgets('someone new counts from the day they come', (t) async {
    final c = await life(t);
    final store = DiaryScope.read(t.element(find.byType(LinesPage)));
    store.addPerson('Imran', since: FuzzyDate.month(year - 5, 5));
    await wait(t, 5);
    c.goTo(year - 5 + 3.4 / 12);
    await wait(t, 80);
    expect(find.textContaining('1 person'), findsOneWidget);
    c.goTo(year - 5 + 5.6 / 12);
    await wait(t, 80);
    expect(find.textContaining('2 people'), findsOneWidget);
  });

  testWidgets('held, the arrow runs and then puts you down; the card moves you too', (t) async {
    final c = await life(t);
    final g = await t.startGesture(t.getCenter(find.bySemanticsLabel('Earlier memory')));
    await wait(t, 130);
    expect(c.data.nowT - c.t, greaterThan(5));
    await g.up();
    await wait(t, 40);
    final at = c.t;
    await wait(t, 20);
    expect(c.t, at);
    c.goTo(c.data.memories.last.t);
    await wait(t, 80);
    await t.fling(find.text('The one 1 years ago'), const Offset(150, 0), 900);
    await wait(t, 80);
    expect(find.text('The one 2 years ago'), findsOneWidget);
    final before = c.t;
    await t.drag(find.text('The one 2 years ago'), const Offset(0, -120));
    await wait(t, 60);
    expect(c.t, lessThan(before));
  });

  testWidgets('large text: the card and the control still fit', (t) async {
    final c = await life(t, scale: 1.6);
    c.previousMemory();
    await wait(t, 80);
    expect(t.takeException(), isNull);
    expect(t.getRect(find.text('The one 1 years ago')).right, lessThan(t.getRect(find.bySemanticsLabel('Earlier memory')).left));
  });

  testWidgets('memories of just you are on your own line', (t) async {
    final c = await life(t);
    final store = DiaryScope.read(t.element(find.byType(LinesPage)));
    store.putEntry(Entry(id: 'walk', date: FuzzyDate.month(year - 1, 11), written: DateTime.now(), text: 'A walk by myself'));
    await wait(t, 5);
    final m = c.data.memories.firstWhere((m) => m.entryId == 'walk');
    expect(m.who, store.you.id);
    await t.tap(find.bySemanticsLabel('Earlier memory'));
    await wait(t, 90);
    expect(find.text('A walk by myself'), findsOneWidget);
    expect(find.text('You'), findsOneWidget);
    // With your line picked out, every memory is yours; with Mum's, hers.
    c.select(store.you.id);
    c.previousMemory();
    await wait(t, 90);
    expect(c.caption.value!.entryId, 'e1');
    expect(find.textContaining('5 memories'), findsOneWidget);
    c
      ..select(c.data.memories.first.who)
      ..goTo(c.data.nowT);
    await wait(t, 90);
    c.previousMemory();
    await wait(t, 90);
    expect(c.caption.value!.entryId, 'e1');
  });

  testWidgets('a diary with nobody else in it still has a life to walk', (t) async {
    await life(t, alone: true);
    expect(find.text('Your life, as lines'), findsNothing);
    await t.tap(find.bySemanticsLabel('Earlier memory'));
    await wait(t, 90);
    expect(find.text('The one 1 years ago'), findsOneWidget);
  });

  testWidgets('the birthday card steps aside for the memories', (t) async {
    final c = await life(t, birthday: false);
    expect(find.text('Where does your line start?'), findsOneWidget);
    c.previousMemory();
    await wait(t, 90);
    expect(find.text('Where does your line start?'), findsNothing);
    expect(find.text('The one 1 years ago'), findsOneWidget);
    c.home();
    await wait(t, 90);
    expect(find.text('Where does your line start?'), findsOneWidget);
  });

  testWidgets('two in one day: Life goes to the one you came from', (t) async {
    final c = await life(t);
    final store = DiaryScope.read(t.element(find.byType(LinesPage)));
    for (final id in ['morning', 'evening']) {
      store.putEntry(Entry(id: id, date: FuzzyDate.month(year - 3, 6), written: DateTime.now(), text: id));
    }
    await wait(t, 5);
    for (final id in ['morning', 'evening']) {
      DiaryScope.nav(t.element(find.byType(LinesPage))).go(1, linesAt: store.entry(id)!.t, linesOf: id);
      await wait(t, 90);
      expect(c.caption.value!.entryId, id);
    }
  });

  testWidgets('nothing moving, nothing drawn; and any touch wakes it', (t) async {
    final c = await life(t);
    Future<void> still(String after) async {
      await wait(t, 150);
      expect(t.binding.hasScheduledFrame, isFalse, reason: after);
    }

    await still('opened');
    for (final (name, go) in <(String, VoidCallback)>[
      ('step', c.previousMemory),
      ('zoom', () => c.setZoom(.5)),
      ('flick', () => c.letGo(-1500)),
      ('aside', () => c.dragBy(const Offset(-60, 0))),
      ('home', c.home),
      ('home again', c.home),
      ('hold', () => c.hold(-1)),
    ]) {
      final before = (c.at, c.zoom, c.cam);
      go();
      await wait(t, 20);
      if (name != 'aside') expect((c.at, c.zoom, c.cam), isNot(before), reason: name);
      if (name == 'hold') c.hold(0);
      await still(name);
    }
    c.setPlaying(true);
    await wait(t, 700);
    expect(c.at, 0);
    await still('played');
  });
}
