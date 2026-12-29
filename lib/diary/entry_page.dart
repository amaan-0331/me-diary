import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:material_ui/material_ui.dart';

import 'ai/talk_page.dart';
import 'feeling.dart';
import 'model.dart';
import 'person_page.dart';
import 'sheets.dart';
import 'store.dart';
import 'theme.dart';
import 'widgets.dart';
import 'write_page.dart';

/// Reading an entry: the date, your words, the photos, who was there, and
/// where it sits on their lines.
class EntryPage extends StatelessWidget {
  const EntryPage({super.key, required this.id, this.over = false});

  final String id;

  /// In the valley: its lantern stays in view above the words.
  final bool over;

  static Route<void> route(String id, {bool over = false}) => diaryRoute((_) => EntryPage(id: id, over: over), name: '/diary/entry', over: over);

  Future<void> _more(BuildContext context, Entry e) async {
    final store = DiaryScope.read(context), hushed = !store.comesUp(e);
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SheetHandle(),
            const SizedBox(height: 8),
            ListTile(
              leading: const Icon(FluentIcons.edit_24_regular, color: Tone.soft),
              title: Text('Edit', style: Txt.sans(15)),
              onTap: () => Navigator.pop(context, 'edit'),
            ),
            // Only a whole date comes up "on this day".
            if (e.date.day != null)
              ListTile(
                leading: Icon(hushed ? FluentIcons.eye_24_regular : FluentIcons.eye_off_24_regular, color: Tone.soft),
                title: Text(hushed ? 'Bring up again' : 'Don’t bring this up', style: Txt.sans(15)),
                onTap: () => Navigator.pop(context, 'hush'),
              ),
            ListTile(
              leading: const Icon(FluentIcons.delete_24_regular, color: Color(0xFFF2766B)),
              title: Text('Delete entry', style: Txt.sans(15, color: const Color(0xFFF2766B))),
              onTap: () => Navigator.pop(context, 'delete'),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (!context.mounted) return;
    if (choice == 'edit') Navigator.push(context, WritePage.route(entryId: e.id));
    if (choice == 'hush') {
      if (hushed) {
        await showHushed(context);
      } else {
        await askToHush(context, e);
      }
      return;
    }
    if (choice == 'delete' &&
        await confirm(context, title: 'Delete this entry?', body: 'Its words and photos will be gone for good.', action: 'Delete')) {
      store.deleteEntry(e.id);
      if (context.mounted) Navigator.pop(context);
    }
  }

  /// The words: on a plain page, or over the valley, where they start below
  /// the lantern and scroll up over it.
  Widget _ground(BuildContext context, List<Widget> words) {
    if (!over) return ListView(padding: const EdgeInsets.fromLTRB(24, 8, 24, 24), children: words);
    final h = MediaQuery.sizeOf(context).height;
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => Navigator.maybePop(context), child: SizedBox(height: h * .34)),
          Container(
            constraints: BoxConstraints(minHeight: h * .6),
            padding: EdgeInsets.fromLTRB(24, 44, 24, 40 + MediaQuery.viewPaddingOf(context).bottom),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: const [0, .16, 1],
                colors: [Tone.page.withValues(alpha: 0), Tone.page.withValues(alpha: .93), Tone.page.withValues(alpha: .97)],
              ),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: words),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = DiaryScope.of(context);
    final e = store.entry(id);
    if (e == null) return const Scaffold();
    final people = e.people.map(store.person).whereType<Person>().toList();
    final paragraphs = e.text.trim().split(RegExp(r'\n\s*\n')).where((p) => p.trim().isNotEmpty).toList();
    final day = e.date.date;
    final meta = [
      if (e.minute != null && day != null) clock(context, e.minute!),
      if (e.weather != null) e.weather!.label(),
      ?e.place,
    ];
    return Scaffold(
      backgroundColor: over ? Colors.transparent : null,
      body: SafeArea(
        bottom: !over,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
              child: Row(
                children: [
                  RoundButton(icon: FluentIcons.arrow_left_24_regular, label: 'Back', filled: over, onTap: () => Navigator.maybePop(context)),
                  const Spacer(),
                  if (e.text.trim().isNotEmpty) TalkAboutButton(entryId: id),
                  TextButton(
                    style: over ? TextButton.styleFrom(backgroundColor: Tone.card) : null,
                    onPressed: () => Navigator.push(context, WritePage.route(entryId: id)),
                    child: Text('Edit', style: Txt.sans(15, color: Tone.soft, weight: FontWeight.w500)),
                  ),
                  if (over) const SizedBox(width: 8),
                  RoundButton(icon: FluentIcons.more_horizontal_24_regular, label: 'More', color: Tone.soft, filled: over, onTap: () => _more(context, e)),
                ],
              ),
            ),
            Expanded(
              child: _ground(context, [
                  if (day != null) ...[
                    Text(weekdayName(day).toUpperCase(), style: Txt.caps(color: Tone.amber, size: 13)),
                    const SizedBox(height: 8),
                  ] else ...[
                    Text(e.date.precision == DatePrecision.month ? 'SOMETIME IN' : 'A MEMORY FROM', style: Txt.caps(color: Tone.amber, size: 13)),
                    const SizedBox(height: 8),
                  ],
                  Text(e.date.label, style: Txt.serif(28, height: 1.2)),
                  if (meta.isNotEmpty || e.feeling != null || e.big != null) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 14,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        for (final m in meta) Text(m, style: Txt.sans(13, color: Tone.sub)),
                        if (e.feeling != null) FeelingLabel(e.feeling!),
                        if (e.big != null) Text('A big day', style: Txt.sans(13, color: Tone.amber)),
                      ],
                    ),
                  ],
                  const SizedBox(height: 18),
                  for (final (i, p) in paragraphs.indexed)
                    Padding(
                      padding: EdgeInsets.only(top: i == 0 ? 0 : 14),
                      child: SelectableText(p.trim(), style: Txt.serif(18, height: 1.7)),
                    ),
                  for (final p in e.photos)
                    Padding(
                      padding: const EdgeInsets.only(top: 18),
                      child: GestureDetector(
                        onTap: () => Navigator.push(context, _PhotoView.route(p)),
                        child: Hero(tag: 'photo-$p', child: DiaryPhoto(p, height: 220, width: double.infinity, radius: 16, cacheWidth: 1000)),
                      ),
                    ),
                  if (people.isNotEmpty) ...[
                    const SizedBox(height: 18),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text('With', style: Txt.sans(13, color: Tone.faint)),
                        for (final p in people) PersonChip(p, onTap: () => Navigator.push(context, PersonPage.route(p.id))),
                      ],
                    ),
                  ],
              ]),
            ),
            if (!over) _OnTheirLine(entry: e, people: people),
          ],
        ),
      ),
    );
  }
}

/// "On Nana’s line · Memory 41 with Nana · see it in Life", or on yours.
class _OnTheirLine extends StatelessWidget {
  const _OnTheirLine({required this.entry, required this.people});

  final Entry entry;
  final List<Person> people;

  @override
  Widget build(BuildContext context) {
    final store = DiaryScope.read(context);
    // Just you: it's on your own line.
    final yours = people.isEmpty, first = yours ? store.you : people.first;
    final n = yours ? 0 : store.entriesWith(first.id).reversed.toList().indexWhere((x) => x.id == entry.id) + 1;
    final names = yours
        ? 'your line'
        : people.length == 1
            ? '${first.called}’s line'
            : people.length == 2
                ? '${people[0].called} & ${people[1].called}’s lines'
                : '${first.called}’s and ${people.length - 1} other lines';
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
      child: Material(
        color: Tone.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: const BorderSide(color: Tone.edge)),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: () {
            DiaryScope.nav(context).go(1, linesAt: entry.t, linesOf: entry.id);
            Navigator.popUntil(context, (r) => r.settings.name == '/diary' || r.isFirst);
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              children: [
                SizedBox(
                  width: 40,
                  height: 40,
                  child: Stack(
                    children: [
                      Positioned(
                        left: 19,
                        top: 0,
                        bottom: 0,
                        child: Container(width: 3, decoration: BoxDecoration(color: first.color, borderRadius: BorderRadius.circular(2))),
                      ),
                      Positioned(
                        left: 14,
                        top: 14,
                        child: Container(
                          width: 13,
                          height: 13,
                          decoration: BoxDecoration(color: Tone.amber, shape: BoxShape.circle, border: Border.all(color: Tone.card, width: 2)),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('On $names', style: Txt.sans(14, weight: FontWeight.w600)),
                      const SizedBox(height: 2),
                      Text(yours ? 'See it in Life' : 'Memory $n with ${first.called} · see it in Life', style: Txt.sans(13, color: Tone.sub)),
                    ],
                  ),
                ),
                const Icon(FluentIcons.chevron_right_20_regular, color: Tone.sub),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PhotoView extends StatelessWidget {
  const _PhotoView(this.name);

  final String name;

  static Route<void> route(String name) => PageRouteBuilder(
        settings: const RouteSettings(name: '/diary/photo'),
        opaque: false,
        barrierColor: Colors.black,
        pageBuilder: (_, _, _) => DiaryPage(child: _PhotoView(name)),
        transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
      );

  @override
  Widget build(BuildContext context) {
    final store = DiaryScope.read(context);
    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        onTap: () => Navigator.pop(context),
        child: Stack(
          children: [
            Positioned.fill(
              child: InteractiveViewer(
                maxScale: 5,
                child: Center(child: Hero(tag: 'photo-$name', child: Image.file(store.photo(name), fit: BoxFit.contain))),
              ),
            ),
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: RoundButton(icon: FluentIcons.dismiss_24_regular, label: 'Close', onTap: () => Navigator.pop(context)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
