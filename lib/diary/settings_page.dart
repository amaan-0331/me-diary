import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:material_ui/material_ui.dart';

import 'backup.dart';
import 'model.dart';
import 'store.dart';
import 'theme.dart';
import 'when_sheet.dart';
import 'widgets.dart';

/// Diary settings: the Google Drive backup, restoring one, and your
/// birthday (where your line starts).
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  static Route<void> route() => diaryRoute((_) => const SettingsPage());

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  bool _busy = false;

  Future<void> _run(Future<void> Function() f) async {
    setState(() => _busy = true);
    try {
      await f();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _say(String s) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));

  Future<void> _choose() => _run(() async {
        final store = DiaryScope.read(context);
        try {
          final ok = await Backup.choose(store);
          if (ok) _say('Backed up. It will keep itself up to date.');
        } catch (e) {
          _say('Couldn’t set up the backup: $e');
        }
      });

  Future<void> _now() => _run(() async {
        final ok = await Backup.backUp(DiaryScope.read(context));
        _say(ok ? 'Backed up' : 'Couldn’t back up. Try choosing the file again.');
      });

  Future<void> _restore() => _run(() async {
        final store = DiaryScope.read(context);
        RestorePlan? plan;
        try {
          plan = await Backup.open();
        } on FormatException catch (e) {
          _say(e.message);
          return;
        } catch (e) {
          _say('Couldn’t open that file: $e');
          return;
        }
        if (plan == null || !mounted) return;
        final ok = await confirm(
          context,
          title: 'Restore this backup?',
          body: '“${plan.name}” has ${plan.entries} entries and ${plan.photos} photos. '
              'It replaces everything in your diary now${store.entries.isEmpty ? '' : ' (${store.entries.length} entries)'}.',
          action: 'Restore',
        );
        if (!ok) return;
        await plan.apply(store);
        _say('Restored ${plan.entries} entries');
      });

  Future<void> _birthday() async {
    final store = DiaryScope.read(context);
    final you = store.you;
    final pick = await pickWhen(
      context,
      initial: you.since ?? FuzzyDate.year(DateTime.now().year - 25),
      title: 'When were you born?',
      subtitle: 'Your line starts here. A year is enough.',
      secondary: 'Not sure',
      secondaryValue: null,
      done: 'Set',
    );
    if (pick == null) return;
    you.since = pick.date;
    store.putPerson(you);
  }

  static String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return 'just now';
    if (d.inMinutes < 60) return '${d.inMinutes} min ago';
    if (d.inHours < 24) return '${d.inHours} h ago';
    return '${d.inDays} days ago';
  }

  @override
  Widget build(BuildContext context) {
    final store = DiaryScope.of(context);
    final uri = Backup.uri(store);
    final at = Backup.lastAt(store);
    final error = Backup.lastError(store);
    final photos = store.entries.fold<int>(0, (a, e) => a + e.photos.length);
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
              child: Row(
                children: [
                  RoundButton(icon: FluentIcons.arrow_left_24_regular, label: 'Back', onTap: () => Navigator.maybePop(context)),
                  const SizedBox(width: 4),
                  Text('Diary settings', style: Txt.serif(24)),
                  const Spacer(),
                  if (_busy) const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                  const SizedBox(width: 12),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                children: [
                  Text('BACKUP', style: Txt.caps(color: Tone.faint, size: 12)),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(color: Tone.card, borderRadius: BorderRadius.circular(18)),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Icon(uri == null ? FluentIcons.cloud_off_24_regular : FluentIcons.cloud_checkmark_24_regular,
                                color: uri == null ? Tone.sub : Tone.amber),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(uri == null ? 'Not backed up yet' : 'Backing up to “${Backup.name(store) ?? Backup.fileName}”',
                                  style: Txt.sans(15, weight: FontWeight.w600)),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          uri == null
                              ? 'Keep a copy of everything, words and photos, in one file on Google Drive. '
                                  'Choose Drive in the picker that opens. After that it updates by itself.'
                              : error != null
                                  ? 'The last backup didn’t work: $error'
                                  : at == null
                                      ? 'Waiting for the first backup.'
                                      : 'Last backed up ${_ago(at)}. Updates a little after you write, and when you leave the app.',
                          style: Txt.sans(13, color: error != null ? const Color(0xFFF2766B) : Tone.sub, height: 1.5),
                        ),
                        const SizedBox(height: 14),
                        if (uri == null)
                          BigButton(label: 'Back up to Google Drive', icon: FluentIcons.cloud_arrow_up_20_regular, onTap: _busy ? null : _choose)
                        else
                          Row(
                            children: [
                              Expanded(child: BigButton(label: 'Back up now', onTap: _busy ? null : _now)),
                              const SizedBox(width: 10),
                              Expanded(child: BigButton(label: 'Change file', primary: false, onTap: _busy ? null : _choose)),
                            ],
                          ),
                        if (uri != null)
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton(
                              onPressed: () => Backup.stop(store),
                              child: Text('Stop backing up', style: Txt.sans(14, color: Tone.sub, weight: FontWeight.w500)),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  _Row(
                    icon: FluentIcons.arrow_download_24_regular,
                    title: 'Restore from a backup',
                    sub: 'Open a backup file (from Drive or anywhere) and replace this diary with it.',
                    onTap: _busy ? null : _restore,
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
                    child: Text(
                      'Your words are also part of your phone’s own Google backup, so they come back when you set up a new phone.',
                      style: Txt.sans(12, color: Tone.faint, height: 1.5),
                    ),
                  ),
                  const SizedBox(height: 24),
                  Text('YOU', style: Txt.caps(color: Tone.faint, size: 12)),
                  const SizedBox(height: 8),
                  _Row(
                    icon: FluentIcons.food_cake_24_regular,
                    title: 'Your birthday',
                    sub: store.you.since?.label ?? 'Not set: Lines starts your line at your first entry',
                    onTap: _birthday,
                  ),
                  const SizedBox(height: 24),
                  Text('YOUR DIARY', style: Txt.caps(color: Tone.faint, size: 12)),
                  const SizedBox(height: 8),
                  Text(
                    '${store.entries.length} entries · ${store.people.length - 1} people · $photos photos\n'
                    'Kept only on this phone, in AMN’s private storage, and in the backup file if you choose one.',
                    style: Txt.sans(13, color: Tone.sub, height: 1.6),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.icon, required this.title, required this.sub, this.onTap});

  final IconData icon;
  final String title;
  final String sub;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: Tone.card,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Icon(icon, color: Tone.soft),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: Txt.sans(15, weight: FontWeight.w600)),
                      const SizedBox(height: 2),
                      Text(sub, style: Txt.sans(13, color: Tone.sub, height: 1.45)),
                    ],
                  ),
                ),
                const Icon(FluentIcons.chevron_right_20_regular, color: Tone.faint),
              ],
            ),
          ),
        ),
      );
}
