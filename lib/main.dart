import 'package:material_ui/material_ui.dart';

import 'diary/ai/ai.dart';
import 'diary/ai/talk_ai.dart';
import 'diary/diary_shell.dart';
import 'diary/quick_note.dart';
import 'diary/store.dart';
import 'diary/theme.dart';
import 'update/update_flow.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  Ai.init();
  TalkAi.init();
  runApp(const DiaryScope(child: MeApp(checkUpdates: true)));
}

/// The home screen's pencil widget: a quick diary note over the home screen
/// (QuickNoteActivity). Its own small app, so it opens fast.
@pragma('vm:entry-point')
void quickNote() {
  WidgetsFlutterBinding.ensureInitialized();
  // Feeling suggestions, if they're on; only the app downloads.
  Ai.init(download: false);
  runApp(const QuickNoteApp());
}

/// Me: the diary, opened straight into its tabs.
class MeApp extends StatefulWidget {
  const MeApp({super.key, this.checkUpdates = false});

  /// Offer an update at startup (update_flow.dart); off in tests.
  final bool checkUpdates;

  @override
  State<MeApp> createState() => _MeAppState();
}

class _MeAppState extends State<MeApp> {
  final _navigator = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    if (widget.checkUpdates) {
      // Updates are offered once, when Me starts.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final context = _navigator.currentState?.overlay?.context;
        if (context != null) offerUpdates(context);
      });
    }
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Me',
        navigatorKey: _navigator,
        debugShowCheckedModeBanner: false,
        theme: diaryTheme(),
        color: Tone.page,
        // The diary's own route, so its pages find it by name ('/diary') as they did in AMN.
        onGenerateInitialRoutes: (_) => [DiaryShell.route()],
        onGenerateRoute: (_) => DiaryShell.route(),
      );
}
