import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:me_diary/diary/health_page.dart';
import 'package:me_diary/diary/theme.dart';
import 'package:me_diary/telemetry/telemetry.dart';

void main() {
  tearDown(HealthLog.instance.clear);

  testWidgets('phone health: memory, smoothness, heaviest screens, and what just happened', (tester) async {
    tester.view.physicalSize = const Size(1080, 4000);
    addTearDown(tester.view.reset);
    HealthLog.instance
      ..sawMemory('/diary/talk', 2900 << 20)
      ..sawMemory('/diary/today', 240 << 20)
      ..add('ai', 'Talk: load model', 'gemma-4-e2b-1 on GPU · loaded in 3200 ms');
    await tester.pumpWidget(MaterialApp(theme: diaryTheme(), home: const HealthPage()));
    await tester.pump();

    expect(find.text('Phone health'), findsOneWidget);
    expect(find.text('Talk it through'), findsOneWidget);
    expect(find.text('2.8 GB'), findsOneWidget);
    expect(find.text('Talk: load model'), findsOneWidget);

    // A new problem shows up while the page is open.
    HealthLog.instance.add('error', 'TalkFailed: engine stopped', 'talk.reply');
    await tester.pump();
    expect(find.text('TalkFailed: engine stopped'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });
}
