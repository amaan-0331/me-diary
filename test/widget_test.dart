import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:me_diary/diary/store.dart';
import 'package:me_diary/main.dart';

void main() {
  testWidgets('a new diary opens on the welcome', (tester) async {
    final store = DiaryStore(Directory.systemTemp.createTempSync('diary'));
    await tester.runAsync(store.load);
    await tester.pumpWidget(DiaryScope(store: store, child: const MeApp()));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Start yours'), findsOneWidget);
    expect(find.text('Diary'), findsNothing);
  });

  testWidgets('Me opens straight into the diary after the welcome', (tester) async {
    final store = DiaryStore(Directory.systemTemp.createTempSync('diary'));
    await tester.runAsync(store.load);
    store.settings['welcomed'] = true;
    await tester.pumpWidget(DiaryScope(store: store, child: const MeApp()));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Diary'), findsOneWidget);
    expect(find.text('Life'), findsOneWidget);
    expect(find.text('Browse'), findsOneWidget);
  });
}
