import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:material_ui/material_ui.dart';

import 'backup.dart';
import 'browse_page.dart';
import 'lines/lines_page.dart';
import 'store.dart';
import 'theme.dart';
import 'today_page.dart';
import 'widgets.dart';

/// The diary: Diary, Lines and Browse, a tab each.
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

  @override
  void initState() {
    super.initState();
    DiaryScope.ensureOpen(context);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _nav ??= DiaryScope.nav(context)
      ..tab = 0
      ..addListener(_onNav);
  }

  void _onNav() {
    if (!mounted) return;
    setState(() => _built.add(_nav!.tab));
  }

  @override
  void dispose() {
    _nav?.removeListener(_onNav);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = DiaryScope.maybeStore(context);
    final tab = _nav!.tab;
    if (store == null || !store.loaded) {
      return const Scaffold(body: Center(child: SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))));
    }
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
      (const LinesIcon(), 'Lines'),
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
