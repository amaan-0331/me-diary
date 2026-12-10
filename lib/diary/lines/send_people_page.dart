import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../handoff.dart';
import '../model.dart';
import '../sheets.dart';
import '../store.dart';
import '../theme.dart';
import '../widgets.dart';
import 'family_file.dart';

/// Picking who to send before sending your people: your family is ticked,
/// friends and others aren't, and any of them can be.
class SendPeoplePage extends StatefulWidget {
  const SendPeoplePage({super.key});

  static Route<void> route() => diaryRoute((_) => const SendPeoplePage(), name: '/diary/people/send', sheet: true);

  @override
  State<SendPeoplePage> createState() => _SendPeoplePageState();
}

class _SendPeoplePageState extends State<SendPeoplePage> {
  late final Set<String> _on;

  @override
  void initState() {
    super.initState();
    _on = {for (final p in _people(DiaryScope.read(context))) if (p.group == PersonGroup.family) p.id};
  }

  static List<Person> _people(DiaryStore store) => [for (final p in store.people) if (!p.isYou && p.name.trim().isNotEmpty) p];

  void _toggle(String id) => setState(() => _on.contains(id) ? _on.remove(id) : _on.add(id));

  Future<void> _send() async {
    final store = DiaryScope.read(context);
    await Handoff.send(familyMessage(store, only: {..._on}));
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final store = DiaryScope.of(context);
    final people = _people(store);
    final n = _on.length;
    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
                child: RoundButton(icon: FluentIcons.dismiss_24_regular, label: 'Close', onTap: () => Navigator.pop(context)),
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                children: [
                  Text('Who to send', style: Txt.serif(28, height: 1.2)),
                  const SizedBox(height: 6),
                  Text(
                    'Only names, dates and who’s who go. Never your entries, photos or places.',
                    style: Txt.sans(14, color: Tone.sub, height: 1.5),
                  ),
                  for (final g in [PersonGroup.family, PersonGroup.friend, PersonGroup.other])
                    if (people.where((p) => p.group == g).toList() case final list when list.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      _GroupHead(
                        title: '${g.title.toUpperCase()} · ${list.length}',
                        all: list.every((p) => _on.contains(p.id)),
                        onTap: () => setState(() {
                          final ids = {for (final p in list) p.id};
                          _on.containsAll(ids) ? _on.removeAll(ids) : _on.addAll(ids);
                        }),
                      ),
                      for (final p in list)
                        CheckRow(
                          key: ValueKey('send-${p.id}'),
                          color: p.color,
                          title: p.name,
                          aka: p.nickname,
                          sub: store.relationToYou(p.id),
                          on: _on.contains(p.id),
                          onTap: () => _toggle(p.id),
                        ),
                    ],
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: BigButton(
                label: n == 0 ? 'Pick someone' : (n == 1 ? 'Send 1 person' : 'Send $n people'),
                onTap: n == 0 ? null : _send,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GroupHead extends StatelessWidget {
  const _GroupHead({required this.title, required this.all, required this.onTap});

  final String title;
  final bool all;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Expanded(child: Text(title, style: Txt.caps(color: Tone.faint, size: 11))),
          TextButton(
            onPressed: onTap,
            style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
            child: Text(all ? 'None' : 'All', style: Txt.sans(13, color: Tone.amber, weight: FontWeight.w500)),
          ),
        ],
      );
}
