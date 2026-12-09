import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:me_diary/diary/store.dart';
import 'package:me_diary/main.dart';

void main() {
  testWidgets('Me opens straight into the diary', (tester) async {
    final store = DiaryStore(Directory.systemTemp.createTempSync('diary'));
    await tester.runAsync(store.load);
    await tester.pumpWidget(DiaryScope(store: store, child: const MeApp()));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Diary'), findsOneWidget);
    expect(find.text('Lines'), findsOneWidget);
    expect(find.text('Browse'), findsOneWidget);
  });
}
