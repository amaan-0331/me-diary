import 'package:material_ui/material_ui.dart';

import 'diary/sky/sky_lab.dart';
import 'diary/theme.dart';

/// The sky on its own, to try before it goes behind your life:
/// `flutter run --profile -t lib/sky_lab.dart`.
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SkyLabApp());
}

class SkyLabApp extends StatelessWidget {
  const SkyLabApp({super.key});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: skyLabPerf,
    builder: (context, perf, _) => MaterialApp(
      title: 'Sky lab',
      debugShowCheckedModeBanner: false,
      showPerformanceOverlay: perf,
      theme: diaryTheme(),
      color: Tone.page,
      home: const DiaryPage(child: SkyLab()),
    ),
  );
}
