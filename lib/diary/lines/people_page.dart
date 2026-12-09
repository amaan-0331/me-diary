import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../handoff.dart';
import '../model.dart';
import '../sheets.dart';
import '../store.dart';
import '../theme.dart';
import '../widgets.dart';
import 'assistant_page.dart';
import 'check_people.dart';
import 'edit_person_page.dart';
import 'family_file.dart';
import 'layout.dart';
import 'lines_page.dart';

/// Everyone on your lines, grouped, with the lines themselves still moving
/// above the list.
class PeoplePage extends StatefulWidget {
  const PeoplePage({super.key});

  static Route<void> route() => diaryRoute((_) => const PeoplePage(), name: '/diary/people', sheet: true);

  @override
  State<PeoplePage> createState() => _PeoplePageState();
}

class _PeoplePageState extends State<PeoplePage> {
  final _q = TextEditingController();
  LinesData? _data;
  int _rev = -1;

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  void _add() {
    final p = DiaryScope.read(context).addPerson('', group: PersonGroup.family);
    Navigator.push(context, EditPersonPage.route(p.id, isNew: true));
  }

  /// Sharing people with family: send yours, or bring in theirs.
  Future<void> _family() async {
    final store = DiaryScope.read(context);
    final family = store.people.where((p) => !p.isYou && p.group == PersonGroup.family && p.name.trim().isNotEmpty).length;
    final pick = await showSheet<int>(
      context,
      Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SheetHandle(),
          sheetTitle('Share with family', 'Only names, dates and who’s who. Never your entries, photos or places.'),
          const SizedBox(height: 8),
          for (final (i, icon, title, sub) in [
            (0, FluentIcons.share_android_24_regular, 'Send yours', family == 0 ? 'Add some family first.' : 'Your family, ${family == 1 ? '1 person' : '$family people'}, to someone who uses Me.'),
            (1, FluentIcons.people_community_add_24_regular, 'Add theirs', 'Share what they sent to Me, or copy it and tap here.'),
          ])
            Builder(
              builder: (context) => ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 2),
                leading: Icon(icon, color: Tone.soft),
                title: Text(title, style: Txt.sans(15, weight: FontWeight.w500)),
                subtitle: Text(sub, style: Txt.sans(13, color: Tone.sub, height: 1.4)),
                enabled: i != 0 || family > 0,
                onTap: () => Navigator.pop(context, i),
              ),
            ),
          SizedBox(height: 12 + MediaQuery.viewPaddingOf(context).bottom),
        ],
      ),
    );
    if (!mounted || pick == null) return;
    if (pick == 0) {
      await Handoff.send(familyMessage(store));
      return;
    }
    final text = await Handoff.clipboard();
    if (!mounted) return;
    if (!Handoff.looksLikeList(text)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Their people aren’t on the clipboard. Copy all of what they sent, or share it to Me.'),
      ));
      return;
    }
    await Navigator.push(context, CheckPeoplePage.route(text!, 'Found on your clipboard'));
  }

  static String _years(DiaryStore store, Person p, LinePerson? l) {
    if (l == null) return '';
    if (p.left != null) return '${l.start.floor()}–${l.end!.floor()}';
    if (p.since == null) return '';
    return '${p.sinceWord == 'Born' ? 'Born' : 'Since'} ${p.since!.year}';
  }

  @override
  Widget build(BuildContext context) {
    final store = DiaryScope.of(context);
    if (_rev != store.revision) {
      _rev = store.revision;
      _data = buildLines(store);
    }
    final data = _data!;
    final q = _q.text.trim().toLowerCase();
    final shown = [for (final p in store.people) if (q.isEmpty || p.matches(q)) p];
    final groups = <PersonGroup, List<Person>>{};
    for (final p in shown) {
      (groups[p.group] ??= []).add(p);
    }
    for (final g in groups.values) {
      g.sort((a, b) => (data.byId[a.id]?.start ?? 0).compareTo(data.byId[b.id]?.start ?? 0));
    }
    return SheetScaffold(
      previewHeight: 214,
      preview: LinesPreview(data: data),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 8, 0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Text('People', style: Txt.serif(26, height: 1.2)),
                const SizedBox(width: 8),
                Text('${store.people.length}', style: Txt.sans(14, color: Tone.faint)),
                const Spacer(),
                RoundButton(
                  icon: FluentIcons.people_community_24_regular,
                  label: 'Share with family',
                  size: 40,
                  onTap: _family,
                ),
                RoundButton(
                  icon: FluentIcons.sparkle_24_regular,
                  label: 'Ask an assistant',
                  size: 40,
                  onTap: () => Navigator.push(context, AssistantPage.route()),
                ),
                const SizedBox(width: 4),
                Pill(
                  onTap: _add,
                  height: 36,
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(FluentIcons.add_16_regular, color: Tone.text),
                    const SizedBox(width: 6),
                    Text('Add', style: Txt.sans(14, weight: FontWeight.w500)),
                  ]),
                ),
                const SizedBox(width: 4),
                TextButton(onPressed: () => Navigator.pop(context), child: const Text('Done')),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
            child: SearchField(controller: _q, hint: 'Search people', onChanged: (_) => setState(() {})),
          ),
          Expanded(
            child: ListView(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 24 + MediaQuery.viewPaddingOf(context).bottom),
              children: [
                for (final g in PersonGroup.values)
                  if (groups[g] case final list?) ...[
                    Padding(
                      padding: const EdgeInsets.only(top: 16, bottom: 2),
                      child: Text(g == PersonGroup.you ? 'YOU' : '${g.title.toUpperCase()} · ${list.length}', style: Txt.caps(color: Tone.faint, size: 12)),
                    ),
                    for (final p in list)
                      _PersonRow(
                        person: p,
                        sub: store.describe(p),
                        right: _years(store, p, data.byId[p.id]),
                        onTap: () => Navigator.push(context, EditPersonPage.route(p.id)),
                      ),
                  ],
                if (store.people.length == 1 && q.isEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: Text(
                      'Add the people who matter: family, friends, anyone with a place in your story. Each gets their own line in Life.',
                      style: Txt.sans(14, color: Tone.sub, height: 1.5),
                    ),
                  ),
                  const SizedBox(height: 16),
                  BigButton(
                    label: 'Ask an assistant to help',
                    icon: FluentIcons.sparkle_24_regular,
                    primary: false,
                    onTap: () => Navigator.push(context, AssistantPage.route()),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'It asks about your family and friends, then gives you something to paste here.',
                    style: Txt.sans(12, color: Tone.faint, height: 1.45),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PersonRow extends StatelessWidget {
  const _PersonRow({required this.person, required this.sub, required this.right, required this.onTap});

  final Person person;
  final String sub;
  final String right;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0xFF262833)))),
          child: Row(
            children: [
              Dot(person.color, size: 12, glow: true),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    NameAka(person.name.isEmpty ? 'Someone new' : person.name, person.nickname),
                    const SizedBox(height: 1),
                    Text(sub, style: Txt.sans(12, color: Tone.sub)),
                  ],
                ),
              ),
              Text(right, style: Txt.sans(13, color: Tone.sub)),
              const SizedBox(width: 4),
              const Icon(FluentIcons.chevron_right_16_regular, size: 16, color: Tone.faint),
            ],
          ),
        ),
      );
}
