import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:material_ui/material_ui.dart';

import 'ai/ai_setup.dart';
import 'ai/talk_page.dart';
import 'entry_page.dart';
import 'model.dart';
import 'settings_page.dart';
import 'sheets.dart';
import 'store.dart';
import 'theme.dart';
import 'widgets.dart';
import 'write_page.dart';

/// The diary's front page: a place to start writing, something from this
/// day in an earlier year, and what you wrote this week.
class TodayPage extends StatelessWidget {
  const TodayPage({super.key});

  static String greeting(int h) => h < 5
      ? 'Good night'
      : h < 12
          ? 'Good morning'
          : h < 17
              ? 'Good afternoon'
              : h < 22
                  ? 'Good evening'
                  : 'Good night';

  @override
  Widget build(BuildContext context) {
    final store = DiaryScope.of(context);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final onThisDay = store.onThisDay(now);
    final recent = <Entry>[], earlier = <Entry>[];
    for (final e in store.entries) {
      final d = e.date.date;
      if (d != null && !d.isAfter(today) && today.difference(d).inDays < 7) {
        recent.add(e);
      } else if (earlier.length < 20 && e.date.t <= yearOf(now)) {
        earlier.add(e);
      }
    }
    void open(Entry e) => Navigator.push(context, EntryPage.route(e.id));
    void write(WriteStart s) => Navigator.push(context, WritePage.route(start: s));
    return Stack(
      children: [
        SafeArea(
          bottom: false,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 100),
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text('${weekdayName(now).toUpperCase()} · ${now.day} ${monthName(now.month).toUpperCase()}', style: Txt.caps(size: 13)),
                  ),
                  const TalkButton(),
                  const SizedBox(width: 8),
                  RoundButton(
                    icon: FluentIcons.search_24_regular,
                    label: 'Search your diary',
                    filled: true,
                    onTap: () => DiaryScope.nav(context).go(2, focusSearch: true),
                  ),
                  const SizedBox(width: 8),
                  RoundButton(
                    icon: FluentIcons.settings_24_regular,
                    label: 'Diary settings',
                    filled: true,
                    onTap: () => Navigator.push(context, SettingsPage.route()),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Text(greeting(now.hour), style: Txt.serif(32, height: 1.15)),
              const SizedBox(height: 18),
              _WriteCard(onWrite: write),
              if (onThisDay.isNotEmpty) ...[
                const SizedBox(height: 18),
                _OnThisDay(entry: onThisDay.first, more: onThisDay.length - 1, onTap: () => open(onThisDay.first)),
              ],
              const SizedBox(height: 18),
              if (store.entries.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    'Your diary is empty. Write about today, or go back: “Old memory” lets you place something years ago, as roughly as you remember it.',
                    style: Txt.sans(14, color: Tone.sub, height: 1.55),
                  ),
                ),
              if (recent.isNotEmpty) ...[
                Padding(padding: const EdgeInsets.fromLTRB(0, 4, 0, 6), child: Text('This week', style: Txt.sans(13, color: Tone.sub, weight: FontWeight.w600))),
                for (final e in recent) EntryTile(e, onTap: () => open(e)),
              ],
              if (earlier.isNotEmpty) ...[
                Padding(
                  padding: EdgeInsets.fromLTRB(0, recent.isEmpty ? 4 : 18, 0, 6),
                  child: Text(recent.isEmpty ? 'Lately' : 'Earlier', style: Txt.sans(13, color: Tone.sub, weight: FontWeight.w600)),
                ),
                for (final e in earlier) EntryTile(e, onTap: () => open(e)),
                if (store.entries.length > recent.length + earlier.length)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Center(
                      child: TextButton(
                        onPressed: () => DiaryScope.nav(context).go(2),
                        child: Text('See everything in Browse', style: Txt.sans(14, color: Tone.amber, weight: FontWeight.w500)),
                      ),
                    ),
                  ),
              ],
            ],
          ),
        ),
        // Beside the + button, until AI is turned on or turned down.
        const Positioned(left: 20, right: 88, bottom: 16, child: AiBanner()),
        Positioned(
          right: 20,
          bottom: 16,
          child: Semantics(
            button: true,
            label: 'Write a new entry',
            child: DecoratedBox(
              decoration: const BoxDecoration(shape: BoxShape.circle, boxShadow: Lift.button),
              child: Material(
                color: Tone.amber,
                shape: const CircleBorder(),
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: () => write(WriteStart.text),
                  child: const SizedBox(width: 56, height: 56, child: Icon(FluentIcons.add_24_regular, color: Tone.onAmber)),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _WriteCard extends StatelessWidget {
  const _WriteCard({required this.onWrite});

  final ValueChanged<WriteStart> onWrite;

  @override
  Widget build(BuildContext context) => Material(
        color: Tone.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: const BorderSide(color: Tone.edge)),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: () => onWrite(WriteStart.text),
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: Text('What stayed with you today?', style: Txt.serif(19, height: 1.45, color: Tone.sub))),
                    const SizedBox(width: 12),
                    Container(
                      width: 40,
                      height: 40,
                      decoration: const BoxDecoration(color: Tone.amber, shape: BoxShape.circle),
                      child: const Icon(FluentIcons.edit_20_regular, color: Tone.onAmber, size: 20),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final (s, icon, label) in const [
                      (WriteStart.photo, FluentIcons.camera_16_regular, 'Photo'),
                      (WriteStart.someone, FluentIcons.person_add_16_regular, 'Someone'),
                      (WriteStart.memory, FluentIcons.history_16_regular, 'Old memory'),
                    ])
                      Material(
                        color: Tone.raised,
                        shape: const StadiumBorder(),
                        child: InkWell(
                          customBorder: const StadiumBorder(),
                          onTap: () => onWrite(s),
                          child: Container(
                            height: 32,
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(icon, size: 16, color: Tone.soft),
                                const SizedBox(width: 6),
                                Text(label, style: Txt.sans(13, color: Tone.soft)),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
}

class _OnThisDay extends StatelessWidget {
  const _OnThisDay({required this.entry, required this.more, required this.onTap});

  final Entry entry;
  final int more;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final store = DiaryScope.read(context);
    final people = entry.people.map(store.person).whereType<Person>().toList();
    final ago = DateTime.now().year - entry.date.year;
    return Material(
      color: Tone.warm,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: const BorderSide(color: Tone.warmEdge)),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 4, 4, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(child: Text('ON THIS DAY · ${entry.date.year}', style: Txt.caps(color: Tone.amber, size: 12))),
                  Text(more > 0 ? '${yearsAgo(ago)} · +$more' : yearsAgo(ago), style: Txt.sans(12, color: Tone.sub)),
                  HushButton(entry, color: Tone.sub),
                ],
              ),
              Padding(
                padding: const EdgeInsets.only(right: 14),
                child: Text(entry.text.trim().isEmpty ? 'A photo' : entry.text.trim(), maxLines: 4, overflow: TextOverflow.ellipsis, style: Txt.serif(16)),
              ),
              if (people.isNotEmpty) ...[
                const SizedBox(height: 10),
                Wrap(spacing: 12, children: [
                  for (final p in people)
                    Row(mainAxisSize: MainAxisSize.min, children: [Dot(p.color), const SizedBox(width: 6), Text(p.called, style: Txt.sans(13, color: Tone.sub))]),
                ]),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
