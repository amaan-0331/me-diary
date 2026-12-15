// The sky held still (while the AI uses the GPU): no wishes or new frames
// while the view moves; let go, it drifts back and moves again.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:me_diary/diary/sky/sky.dart';

void main() {
  testWidgets('held: no wish, and moving the view draws nothing; let go, it drifts back', (t) async {
    final sky = SkyController();
    addTearDown(sky.dispose);
    Future<void> show({required bool hold}) => t.pumpWidget(Sky(controller: sky, hold: hold));

    await show(hold: true);
    await t.pump();
    final box = t.renderObject<RenderBox>(find.byType(CustomPaint));
    expect(sky.wish(), isFalse);

    sky.at = const Offset(0, -400);
    expect(box.debugNeedsPaint, isFalse, reason: 'held: the view moved, the sky stays');
    expect(t.binding.hasScheduledFrame, isFalse);

    await show(hold: false);
    expect(t.binding.hasScheduledFrame, isTrue, reason: 'let go: it drifts to where the view is');
    for (var i = 0; i < 70; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
    expect(t.binding.hasScheduledFrame, isFalse, reason: 'and then stops');

    sky.at = const Offset(0, -500);
    expect(box.debugNeedsPaint, isTrue, reason: 'not held: it follows the view');
    await t.pump();
    expect(sky.wish(), isTrue);
    await t.pump(const Duration(seconds: 10));
  });
}
