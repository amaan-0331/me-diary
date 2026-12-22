import 'dart:async';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../telemetry/telemetry.dart';
import 'backup.dart';
import 'browse_page.dart';
import 'first_run/first_run.dart';
import 'handoff.dart';
import 'lines/check_people.dart';
import 'lines/lines_page.dart';
import 'store.dart';
import 'theme.dart';
import 'today_page.dart';
import 'valley/on.dart';
import 'valley/pieces.dart' show dark;
import 'valley/valley_page.dart';
import 'widgets.dart';

/// The diary: Diary, Life and Browse, a tab each. Or, for anyone who turned
/// it on in Settings, the valley, which does everything they do.
class DiaryShell extends StatefulWidget {
  const DiaryShell({super.key});

  static const routeName = '/diary';

  static Route<void> route() => diaryRoute((_) => const DiaryShell(), name: routeName);

  @override
  State<DiaryShell> createState() => _DiaryShellState();
}

class _DiaryShellState extends State<DiaryShell> {
  DiaryNav? _nav;
  final _built = <int>{0};

  /// Showing the welcome, once the diary is open and it's needed.
  bool? _welcome;
  StreamSubscription<HandoffEvent>? _events;

  @override
  void initState() {
    super.initState();
    DiaryScope.ensureOpen(context);
    ValleyGate.state.addListener(_onGate);
    _events = Handoff.events.listen((e) {
      if (e == HandoffEvent.shared) _takeShared();
    });
  }

  void _onGate() {
    if (mounted) setState(() {});
  }

  /// A list of people shared to Me (the welcome takes its own).
  Future<void> _takeShared() async {
    if (_welcome != false || !mounted) return;
    final text = await Handoff.takeShared();
    if (text == null || !mounted) return;
    await Navigator.push(context, CheckPeoplePage.route(text, 'Shared to Me'));
  }

  void _opened(DiaryStore store) {
    _welcome = needsWelcome(store);
    if (_welcome!) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Someone who's written before never sees the welcome later.
      if (store.settings['welcomed'] != true) store.setSetting('welcomed', true);
      _takeShared();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _nav ??= DiaryScope.nav(context)
      ..tab = 0
      ..addListener(_onNav);
  }

  /// Each tab as a screen, for the reports and the Health page.
  static const _tabs = ['/diary/today', '/diary/life', '/diary/browse'];
  int? _shown;
  static const _inValley = -2;

  void _onNav() {
    // The valley goes there itself.
    if (!mounted || _shown == _inValley) return;
    setState(() => _built.add(_nav!.tab));
    _showing(_nav!.tab);
  }

  void _showing(int tab) {
    if (_shown == tab) return;
    _shown = tab;
    Telemetry.tab(tab == _inValley ? '/diary/valley' : _tabs[tab]);
  }

  @override
  void dispose() {
    ValleyGate.state.removeListener(_onGate);
    _nav?.removeListener(_onNav);
    _events?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = DiaryScope.maybeStore(context);
    final tab = _nav!.tab;
    if (store == null || !store.loaded) {
      return const Scaffold(body: Center(child: SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))));
    }
    if (_welcome == null) _opened(store);
    if (_welcome!) {
      if (_shown != -1) {
        _shown = -1;
        Telemetry.tab('/diary/welcome');
      }
      return FirstRun(
        onDone: () {
          setState(() => _welcome = false);
          _nav!.go(0);
        },
      );
    }
    if (store.settings[valleyKey] == true) {
      switch (ValleyGate.state.value) {
        case ValleyState.ready:
          _showing(_inValley);
          return const BackupWatcher(child: ValleyPage());
        case ValleyState.off:
          WidgetsBinding.instance.addPostFrameCallback((_) => ValleyGate.start());
          return const Scaffold(backgroundColor: dark);
        case ValleyState.starting:
          return const Scaffold(backgroundColor: dark);
        case ValleyState.unsupported || ValleyState.crashed:
          // The plain pages; Settings says why.
          break;
      }
    }
    if (_shown == null || _shown! < 0) _showing(tab);
    return BackupWatcher(
      child: PopScope(
        canPop: tab == 0,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _nav!.go(0);
        },
        child: Scaffold(
          body: IndexedStack(
            index: tab,
            children: [
              for (var i = 0; i < 3; i++)
                TickerMode(
                  enabled: i == tab,
                  child: _built.contains(i) || i == tab
                      ? switch (i) {
                          0 => const TodayPage(),
                          1 => const LinesPage(),
                          _ => const BrowsePage(),
                        }
                      : const SizedBox.shrink(),
                ),
            ],
          ),
          bottomNavigationBar: _NavBar(index: tab, onTap: (i) => _nav!.go(i)),
        ),
      ),
    );
  }
}

class _NavBar extends StatelessWidget {
  const _NavBar({required this.index, required this.onTap});

  final int index;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final items = [
      (const Icon(FluentIcons.book_24_regular), 'Diary'),
      (const LinesIcon(), 'Life'),
      (const Icon(FluentIcons.calendar_ltr_24_regular), 'Browse'),
    ];
    return Container(
      decoration: const BoxDecoration(color: Tone.bar, border: Border(top: BorderSide(color: Tone.rule))),
      padding: EdgeInsets.only(bottom: MediaQuery.viewPaddingOf(context).bottom),
      height: 76 + MediaQuery.viewPaddingOf(context).bottom,
      child: Row(
        children: [
          for (final (i, (icon, label)) in items.indexed)
            Expanded(
              child: Semantics(
                selected: i == index,
                button: true,
                label: label,
                excludeSemantics: true,
                child: InkResponse(
                  onTap: () => onTap(i),
                  radius: 40,
                  child: IconTheme(
                    data: IconThemeData(color: i == index ? Tone.amber : Tone.sub, size: 22),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        icon,
                        const SizedBox(height: 4),
                        Text(label, style: Txt.sans(12, color: i == index ? Tone.amber : Tone.sub, weight: i == index ? FontWeight.w600 : FontWeight.w500)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
