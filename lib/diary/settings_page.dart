import 'package:flutter/services.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../telemetry/telemetry.dart';
import '../update/update_flow.dart';
import 'ai/ai.dart';
import 'ai/ai_setup.dart';
import 'ai/talk_ai.dart';
import 'ai/talk_models.dart';
import 'ai/talk_models_page.dart';
import 'backup.dart';
import 'health_page.dart';
import 'model.dart';
import 'sheets.dart';
import 'store.dart';
import 'theme.dart';
import 'valley/land.dart' show Hour;
import 'valley/on.dart';
import 'valley/valley_intro.dart';
import 'when_sheet.dart';
import 'widgets.dart';

/// Diary settings: the Google Drive backup, restoring one, and your
/// birthday (where your line starts).
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  static Route<void> route() => diaryRoute((_) => const SettingsPage(), name: '/diary/settings');

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  bool _busy = false;

  /// What's going on while [_busy], for the backup card.
  String? _doing;

  @override
  void initState() {
    super.initState();
    Backup.refresh();
  }

  Future<void> _run(String doing, Future<void> Function() f) async {
    setState(() {
      _busy = true;
      _doing = doing;
    });
    try {
      await f();
    } on PlatformException catch (e) {
      _say(e.message ?? e.code);
    } on FormatException catch (e) {
      _say(e.message);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _doing = null;
        });
      }
    }
  }

  void _say(String s) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));
  }

  /// Sign in, then, if Drive already has a backup, ask what to do with it
  /// (the way WhatsApp asks on a new phone).
  Future<void> _connect() => _run('Signing in…', () async {
        final store = DiaryScope.read(context);
        final before = Backup.status.value;
        final account = await Backup.connect();
        if (account == null || !mounted) return;
        // Signing in again to the same account: carry on.
        if (before.enabled && before.account == account) {
          await Backup.backUp();
          _say('Backed up');
          return;
        }
        setState(() => _doing = 'Looking for a backup…');
        final plan = await Backup.find();
        if (plan != null) {
          if (!mounted) return;
          final choice = await _found(context, plan, account, store.entries.length);
          if (choice == null) {
            await Backup.turnOff();
            return;
          }
          if (choice == _Choice.restore) {
            setState(() => _doing = 'Restoring…');
            await plan.apply(store);
            await Backup.enable();
            _say('Restored ${plan.entries} entries. Backing up to $account');
            return;
          }
        }
        await Backup.enable();
        if (store.entries.isNotEmpty) {
          setState(() => _doing = 'Backing up…');
          await Backup.backUp();
        }
        _say('Backing up to $account');
      });

  Future<void> _now() => _run('Backing up…', () async {
        await DiaryScope.read(context).flush();
        await Backup.backUp();
        _say('Backed up');
      });

  Future<void> _turnOff() async {
    final ok = await confirm(
      context,
      title: 'Turn off backup?',
      body: 'Me stops backing up and signs out of Google. The last backup stays in your Drive, '
          'and you can restore it when you sign in again.',
      action: 'Turn off',
    );
    if (ok) await _run('Turning off…', Backup.turnOff);
  }

  Future<void> _frequency() async {
    final current = Backup.status.value.frequency;
    final pick = await showModalBottomSheet<BackupFrequency>(
      context: context,
      useSafeArea: true,
      builder: (context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SheetHandle(),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
            child: Text('Back up to Google Drive', style: Txt.serif(24, height: 1.25)),
          ),
          for (final f in BackupFrequency.values)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: ChoiceRow(
                color: f == BackupFrequency.manual ? Tone.dim : Tone.amber,
                title: f.label,
                sub: f == BackupFrequency.write ? 'A little after you write, and when you leave the app' : null,
                on: f == current,
                onTap: () => Navigator.pop(context, f),
              ),
            ),
          SizedBox(height: 16 + MediaQuery.viewPaddingOf(context).bottom),
        ],
      ),
    );
    if (pick != null && pick != current) await Backup.configure(frequency: pick);
  }

  Future<void> _restoreDrive() => _run('Looking for a backup…', () async {
        final store = DiaryScope.read(context);
        final st = Backup.status.value;
        var account = st.account;
        if (!st.enabled || account == null) {
          setState(() => _doing = 'Signing in…');
          account = await Backup.connect();
          if (account == null) return;
          setState(() => _doing = 'Looking for a backup…');
        }
        final plan = await Backup.find();
        if (plan == null) {
          _say('There’s no diary backup in $account’s Google Drive');
          if (!st.enabled) await Backup.turnOff();
          return;
        }
        if (!mounted) return;
        final ok = await confirm(
          context,
          title: 'Restore this backup?',
          body: 'The backup from ${_when(context, plan.at!)} has ${plan.entries} entries and ${plan.photos} photos. '
              'It replaces everything in your diary now${store.entries.isEmpty ? '' : ' (${store.entries.length} entries)'}.',
          action: 'Restore',
        );
        if (!ok) {
          if (!st.enabled) await Backup.turnOff();
          return;
        }
        setState(() => _doing = 'Restoring…');
        await plan.apply(store);
        await Backup.enable();
        _say('Restored ${plan.entries} entries');
      });

  Future<void> _saveLocal() => _run('Saving…', () async {
        await DiaryScope.read(context).flush();
        await Backup.saveLocal();
        _say('Saved on this phone');
      });

  Future<void> _restoreLocal() => _run('Opening…', () async {
        final store = DiaryScope.read(context);
        final plan = await Backup.openLocal();
        if (plan == null || !mounted) return;
        final ok = await confirm(
          context,
          title: 'Restore this backup?',
          body: '“${plan.name ?? 'The backup'}” has ${_n(plan.entries, 'entry', 'entries')} and ${_n(plan.photos, 'photo')}. '
              'It replaces everything in your diary now${store.entries.isEmpty ? '' : ' (${_n(store.entries.length, 'entry', 'entries')})'}.',
          action: 'Restore',
        );
        if (!ok) return;
        setState(() => _doing = 'Restoring…');
        await plan.apply(store);
        _say('Restored ${_n(plan.entries, 'entry', 'entries')}');
      });

  Future<void> _removeAi() async {
    final ok = await confirm(
      context,
      title: 'Remove the download?',
      body: 'Feeling suggestions turn off and ${downloadSize()} is freed. You can download it again anytime.',
      action: 'Remove',
    );
    if (ok) await Ai.instance.remove();
  }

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

  @override
  Widget build(BuildContext context) {
    final store = DiaryScope.of(context);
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
                  const UpdateRow(),
                  Text('BACKUP', style: Txt.caps(color: Tone.faint, size: 12)),
                  const SizedBox(height: 8),
                  ValueListenableBuilder(
                    valueListenable: Backup.status,
                    builder: (context, st, _) => _BackupCard(
                      status: st,
                      busy: _busy,
                      doing: _doing,
                      onConnect: _connect,
                      onBackUp: _now,
                      onFrequency: _frequency,
                      onCellular: (v) => Backup.configure(cellular: v),
                      onTurnOff: _turnOff,
                    ),
                  ),
                  const SizedBox(height: 10),
                  ValueListenableBuilder(
                    valueListenable: Backup.status,
                    builder: (context, st, _) => _LocalCard(
                      status: st,
                      busy: _busy,
                      onOn: Backup.setLocal,
                      onSave: _saveLocal,
                    ),
                  ),
                  const SizedBox(height: 24),
                  Text('RESTORE', style: Txt.caps(color: Tone.faint, size: 12)),
                  const SizedBox(height: 8),
                  _Row(
                    icon: FluentIcons.cloud_arrow_down_24_regular,
                    title: 'Restore from Google Drive',
                    sub: 'Bring back the diary backed up to your Google account. It replaces this diary.',
                    onTap: _busy ? null : _restoreDrive,
                  ),
                  const SizedBox(height: 10),
                  _Row(
                    icon: FluentIcons.phone_arrow_right_24_regular,
                    title: 'Restore from this phone',
                    sub: 'Pick a backup file, like the one in Documents/Me, or AMN’s in Documents/AMN. It replaces this diary.',
                    onTap: _busy ? null : _restoreLocal,
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
                    child: Text(
                      'Your words are also part of your phone’s own Google backup, so they come back when you set up a new phone. '
                      'Photos come back from either backup.',
                      style: Txt.sans(12, color: Tone.faint, height: 1.5),
                    ),
                  ),
                  const SizedBox(height: 24),
                  Text('YOU', style: Txt.caps(color: Tone.faint, size: 12)),
                  const SizedBox(height: 8),
                  _Row(
                    icon: FluentIcons.food_cake_24_regular,
                    title: 'Your birthday',
                    sub: store.you.since?.label ?? 'Not set: your line starts at your first entry',
                    onTap: _birthday,
                  ),
                  if (store.hushedEntries.length + store.hushedPeople.length case final n when n > 0) ...[
                    const SizedBox(height: 10),
                    _Row(
                      icon: FluentIcons.eye_off_24_regular,
                      title: 'Not brought up',
                      sub: [
                        if (store.hushedEntries.isNotEmpty) _n(store.hushedEntries.length, 'memory', 'memories'),
                        for (final p in store.hushedPeople) 'Anything with ${p.called}',
                      ].join(', '),
                      onTap: () => showHushed(context),
                    ),
                  ],
                  const SizedBox(height: 24),
                  Text('AI ON THIS PHONE', style: Txt.caps(color: Tone.faint, size: 12)),
                  const SizedBox(height: 8),
                  ListenableBuilder(listenable: Ai.instance, builder: (context, _) => _AiCard(onRemove: _removeAi)),
                  const SizedBox(height: 24),
                  Text('EXPERIMENTAL', style: Txt.caps(color: Tone.faint, size: 12)),
                  const SizedBox(height: 8),
                  ValueListenableBuilder(valueListenable: ValleyGate.state, builder: (context, state, _) => _ValleyCard(store: store, state: state)),
                  const SizedBox(height: 24),
                  Text('REPORTS', style: Txt.caps(color: Tone.faint, size: 12)),
                  const SizedBox(height: 8),
                  const _ReportsCard(),
                  const SizedBox(height: 24),
                  Text('YOUR DIARY', style: Txt.caps(color: Tone.faint, size: 12)),
                  const SizedBox(height: 8),
                  Text(
                    '${store.entries.length} entries · ${store.people.length - 1} people · $photos photos\n'
                    'Kept in Me’s private storage, in Documents/Me, and in your Google Drive if you back up.',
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

/// AI on this phone: feeling suggestions (on, off, how the download's
/// going) and what's coming.
class _AiCard extends StatelessWidget {
  const _AiCard({required this.onRemove});

  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final ai = Ai.instance;
    final on = ai.on == true;
    final state = ai.state;
    final value = !on
        ? (state == ModelState.unsupported ? 'This phone can’t run it' : 'Off')
        : switch (state) {
            ModelState.ready => 'On · uses ${downloadSize()}',
            ModelState.downloading => 'Downloading · ${(ai.progress * 100).floor()}%',
            ModelState.preparing => 'Getting ready',
            ModelState.failed => 'The download stopped · Try again',
            ModelState.unsupported => 'This phone can’t run it',
            ModelState.none => 'Not downloaded · Download',
          };
    // The first time, it's turned on the way the banner does: what it is first.
    void toggle(bool v) => ai.on == null && v ? Navigator.push(context, AiSetup.route()) : ai.setOn(v);
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 6, 12, 6),
      decoration: BoxDecoration(color: Tone.card, borderRadius: BorderRadius.circular(18)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Setting(
            title: 'Feeling suggestions',
            value: value,
            trailing: Switch(value: on, activeTrackColor: Tone.amber, onChanged: state == ModelState.unsupported ? null : toggle),
            onTap: state == ModelState.unsupported
                ? null
                : on && (state == ModelState.failed || state == ModelState.none)
                    ? ai.download
                    : () => toggle(!on),
          ),
          if (on && state == ModelState.downloading)
            Padding(
              padding: const EdgeInsets.only(bottom: 10, right: 4),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(value: ai.progress, minHeight: 4, color: Tone.amber, backgroundColor: Tone.edge),
              ),
            ),
          ListenableBuilder(
            listenable: TalkAi.instance,
            builder: (context, _) {
              final talk = TalkAi.instance;
              final m = talk.chosen;
              final value = m == null
                  ? (talk.possible ? 'Chat about your day, on your phone' : 'This phone can’t run it')
                  : switch (talk.state) {
                      ModelState.ready => '${m.name} · uses ${sizeLabel(m.bytes)}',
                      ModelState.downloading => '${m.name} · downloading ${(talk.progress * 100).floor()}%',
                      ModelState.failed => '${m.name} · the download stopped',
                      _ => m.name,
                    };
              final setting = _Setting(
                title: 'Talk it through',
                value: value,
                onTap: talk.possible ? () => Navigator.push(context, TalkModelsPage.route(thenTalk: false)) : null,
              );
              if (m == null) return setting;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  setting,
                  // For the curious: what other on-phone AI apps show.
                  _Setting(
                    title: 'Speed details',
                    value: 'Under each reply: graphics chip or processor, tokens a second',
                    trailing: Switch(value: talk.details, activeTrackColor: Tone.amber, onChanged: talk.setDetails),
                    onTap: () => talk.setDetails(!talk.details),
                  ),
                ],
              );
            },
          ),
          if (ai.downloaded && state != ModelState.downloading)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(0, 44)),
                onPressed: onRemove,
                child: Text('Remove the download (${downloadSize()})', style: Txt.sans(14, color: Tone.sub, weight: FontWeight.w500)),
              ),
            ),
        ],
      ),
    );
  }
}

/// The valley instead of the tabs: off until you've seen what it is.
class _ValleyCard extends StatelessWidget {
  const _ValleyCard({required this.store, required this.state});

  final DiaryStore store;
  final ValleyState state;

  Future<void> _turn(BuildContext context, bool on) async {
    if (!on) return store.setSetting(valleyKey, null);
    final nav = Navigator.of(context), yes = await nav.push(ValleyIntro.route());
    if (yes != true) return;
    store.setSetting(valleyKey, true);
    // Straight there.
    nav.popUntil((r) => r.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    final on = store.settings[valleyKey] == true;
    final light = Hour.values.asNameMap()[store.settings[valleyLightKey]];
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 6, 12, 6),
      decoration: BoxDecoration(color: Tone.card, borderRadius: BorderRadius.circular(18)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Setting(
            title: 'The valley',
            value: switch (state) {
              ValleyState.unsupported when on => 'This phone can’t draw it, so you have the usual pages',
              ValleyState.crashed when on => 'It stopped twice while opening, so you have the usual pages',
              _ => on ? 'On · your diary is a place you walk through' : 'Your diary as a place you walk through',
            },
            trailing: Switch(value: on, activeTrackColor: Tone.amber, onChanged: (v) => _turn(context, v)),
            onTap: () => _turn(context, !on),
          ),
          if (on && (state == ValleyState.crashed || state == ValleyState.unsupported))
            _Setting(title: 'Try it again', value: 'It may have been a one-off', onTap: ValleyGate.again)
          else if (on) ...[
            _Setting(title: 'Light', value: light?.label ?? 'Follows the day', onTap: () => _light(context, light)),
            _Setting(title: 'How it works', value: 'See the introduction again', onTap: () => Navigator.push(context, ValleyIntro.route(again: true))),
          ],
        ],
      ),
    );
  }

  Future<void> _light(BuildContext context, Hour? now) async {
    final pick = await showSheet<(Hour?,)>(
      context,
      Builder(
        builder: (context) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SheetHandle(),
            sheetTitle('The valley’s light'),
            for (final h in [null, ...Hour.values])
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: ChoiceRow(
                  color: Tone.amber,
                  title: h?.label ?? 'Follows the day',
                  sub: h == null ? 'Bright by day, gold at sunset, stars at night' : null,
                  on: h == now,
                  onTap: () => Navigator.pop(context, (h,)),
                ),
              ),
            SizedBox(height: 16 + MediaQuery.viewPaddingOf(context).bottom),
          ],
        ),
      ),
    );
    if (pick != null) store.setSetting(valleyLightKey, pick.$1?.name);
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

String _n(int n, String one, [String? many]) => '$n ${n == 1 ? one : many ?? '${one}s'}';

/// "today at 14:02", "yesterday at 9:15 am", "3 Dec", "3 Dec 2025".
String _when(BuildContext context, DateTime t) {
  final now = DateTime.now();
  final days = DateTime(now.year, now.month, now.day).difference(DateTime(t.year, t.month, t.day)).inDays;
  final at = clock(context, t.hour * 60 + t.minute);
  if (days == 0) return now.difference(t).inMinutes < 1 ? 'just now' : 'today at $at';
  if (days == 1) return 'yesterday at $at';
  final date = '${t.day} ${monthName(t.month).substring(0, 3)}';
  return t.year == now.year ? date : '$date ${t.year}';
}

String _bytes(int b) {
  if (b < 1024) return '$b B';
  if (b < 1024 * 1024) return '${(b / 1024).round()} KB';
  if (b < 1024 * 1024 * 1024) return '${(b / (1024 * 1024)).toStringAsFixed(1)} MB';
  return '${(b / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}

enum _Choice { restore, keep }

/// "Backup found": restore it, or keep the diary on this phone (whose next
/// backup replaces it). Null if dismissed.
Future<_Choice?> _found(BuildContext context, RestorePlan plan, String account, int local) => showModalBottomSheet<_Choice>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SheetHandle(),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Backup found', style: Txt.serif(24, height: 1.25)),
                const SizedBox(height: 4),
                Text(account, style: Txt.sans(14, color: Tone.sub, height: 1.5)),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(color: Tone.raised, borderRadius: BorderRadius.circular(18)),
              child: Row(
                children: [
                  const Icon(FluentIcons.cloud_checkmark_24_regular, color: Tone.amber),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Backed up ${_when(context, plan.at!)}', style: Txt.sans(15, weight: FontWeight.w600)),
                        const SizedBox(height: 2),
                        Text(
                          '${_n(plan.entries, 'entry', 'entries')} · ${_n(plan.photos, 'photo')} · ${_bytes(plan.size ?? 0)}',
                          style: Txt.sans(13, color: Tone.sub, height: 1.45),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
            child: Text(
              local == 0
                  ? 'Restore it to bring your diary back. If you don’t, your next backup replaces it.'
                  : 'Restoring replaces the ${_n(local, 'entry', 'entries')} on this phone. '
                      'Keeping this phone’s diary replaces the backup in Drive instead.',
              style: Txt.sans(13, color: Tone.sub, height: 1.5),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(20, 18, 20, 16 + MediaQuery.viewPaddingOf(context).bottom),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                BigButton(label: 'Restore', onTap: () => Navigator.pop(context, _Choice.restore)),
                const SizedBox(height: 10),
                BigButton(
                  label: local == 0 ? 'Don’t restore' : 'Keep this phone’s diary',
                  primary: false,
                  onTap: () => Navigator.pop(context, _Choice.keep),
                ),
              ],
            ),
          ),
        ],
      ),
    );

/// The Google Drive backup: signing in, where it's at, and how it runs.
class _BackupCard extends StatelessWidget {
  const _BackupCard({
    required this.status,
    required this.busy,
    required this.doing,
    required this.onConnect,
    required this.onBackUp,
    required this.onFrequency,
    required this.onCellular,
    required this.onTurnOff,
  });

  final BackupStatus status;
  final bool busy;
  final String? doing;
  final VoidCallback onConnect;
  final VoidCallback onBackUp;
  final VoidCallback onFrequency;
  final ValueChanged<bool> onCellular;
  final VoidCallback onTurnOff;

  static const _red = Color(0xFFF2766B);

  @override
  Widget build(BuildContext context) {
    final st = status;
    final on = st.enabled && st.account != null;
    final working = busy || st.running;
    final icon = !on
        ? FluentIcons.cloud_off_24_regular
        : working
            ? FluentIcons.cloud_sync_24_regular
            : st.error != null
                ? FluentIcons.cloud_dismiss_24_regular
                : FluentIcons.cloud_checkmark_24_regular;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: Tone.card, borderRadius: BorderRadius.circular(18)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, color: !on ? Tone.sub : st.error != null && !working ? _red : Tone.amber),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(on ? 'Google Drive' : 'Not backed up', style: Txt.sans(15, weight: FontWeight.w600)),
                    if (on) Text(st.account!, style: Txt.sans(13, color: Tone.sub)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (working)
            ValueListenableBuilder(
              valueListenable: Backup.progress,
              builder: (context, p, _) {
                final photos = p != null && p.$2 > 0 && p.$1 < p.$2;
                final what = doing ?? 'Backing up…';
                return Row(
                  children: [
                    const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        photos ? '$what Photo ${p.$1 + 1} of ${p.$2}' : what,
                        style: Txt.sans(13, color: Tone.sub, height: 1.5),
                      ),
                    ),
                  ],
                );
              },
            )
          else
            Text(
              !on
                  ? 'Back up your words and photos to your Google account, the way WhatsApp does. '
                      'They go to a private folder in your Drive that only Me can open, and stay up to date by themselves.'
                  : st.error != null
                      ? 'The last backup didn’t work: ${st.error}'
                      : st.lastAt == null
                          ? 'Waiting for the first backup.'
                          : 'Last backup ${_when(context, st.lastAt!)}${st.size == null ? '' : ' · ${_bytes(st.size!)}'}',
              style: Txt.sans(13, color: on && st.error != null ? _red : Tone.sub, height: 1.5),
            ),
          const SizedBox(height: 14),
          if (!on)
            BigButton(label: 'Back up to Google Drive', icon: FluentIcons.cloud_arrow_up_20_regular, onTap: busy ? null : onConnect)
          else if (st.needsSignIn)
            BigButton(label: 'Sign in again', onTap: working ? null : onConnect)
          else
            BigButton(label: 'Back up', icon: FluentIcons.cloud_arrow_up_20_regular, onTap: working ? null : onBackUp),
          if (on) ...[
            const SizedBox(height: 8),
            _Setting(title: 'Back up', value: st.frequency.label, onTap: busy ? null : onFrequency),
            _Setting(
              title: 'Use mobile data',
              value: st.cellular ? 'Backups can use mobile data' : 'Backups wait for Wi-Fi',
              trailing: Switch(
                value: st.cellular,
                activeTrackColor: Tone.amber,
                onChanged: busy ? null : onCellular,
              ),
              onTap: busy ? null : () => onCellular(!st.cellular),
            ),
            _Setting(title: 'Google account', value: '${st.account} · Change', onTap: working ? null : onConnect),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(0, 44)),
                onPressed: working ? null : onTurnOff,
                child: Text('Turn off backup', style: Txt.sans(14, color: Tone.sub, weight: FontWeight.w500)),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Crash and speed reports: on or off, and the phone's own health page.
class _ReportsCard extends StatelessWidget {
  const _ReportsCard();

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: Telemetry.on,
        builder: (context, on, _) => Container(
          padding: const EdgeInsets.fromLTRB(16, 6, 12, 6),
          decoration: BoxDecoration(color: Tone.card, borderRadius: BorderRadius.circular(18)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Setting(
                title: 'Send crash and speed reports',
                value: 'Crashes, slow screens, memory and AI speed, so they can be fixed. Never your words, people, places or photos.',
                trailing: Switch(value: on, activeTrackColor: Tone.amber, onChanged: Telemetry.setOn),
                onTap: () => Telemetry.setOn(!on),
              ),
              _Setting(
                title: 'Phone health',
                value: 'Memory, smoothness, AI speed and recent problems on this phone',
                onTap: () => Navigator.push(context, HealthPage.route()),
              ),
            ],
          ),
        ),
      );
}

/// A setting inside the backup card: a title, its value, and a way to change it.
class _Setting extends StatelessWidget {
  const _Setting({required this.title, required this.value, this.trailing, this.onTap});

  final String title;
  final String value;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: Txt.sans(15, weight: FontWeight.w500)),
                    const SizedBox(height: 2),
                    Text(value, style: Txt.sans(13, color: Tone.sub, height: 1.4)),
                  ],
                ),
              ),
              trailing ?? const Icon(FluentIcons.chevron_right_20_regular, color: Tone.faint),
            ],
          ),
        ),
      );
}

/// The copy on the phone, outside Me: on or off, and where it's at.
class _LocalCard extends StatelessWidget {
  const _LocalCard({required this.status, required this.busy, required this.onOn, required this.onSave});

  final BackupStatus status;
  final bool busy;
  final ValueChanged<bool> onOn;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    final st = status;
    final error = st.localOn && st.localError != null;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: Tone.card, borderRadius: BorderRadius.circular(18)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(FluentIcons.phone_24_regular, color: !st.localOn ? Tone.sub : error ? _BackupCard._red : Tone.amber),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Copy on this phone', style: Txt.sans(15, weight: FontWeight.w600)),
                    Text(st.localWhere ?? 'Documents/Me', style: Txt.sans(13, color: Tone.sub)),
                  ],
                ),
              ),
              Switch(value: st.localOn, activeTrackColor: Tone.amber, onChanged: busy ? null : onOn),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            !st.localOn
                ? 'Off. Turn it on to keep a copy of your words and photos on this phone that stays even if Me is uninstalled.'
                : error
                    ? 'The last copy didn’t work: ${st.localError}'
                    : st.localAt == null
                        ? 'Saved by itself a little after you write. It stays even if Me is uninstalled.'
                        : 'Saved ${_when(context, st.localAt!)}${st.localSize == null ? '' : ' · ${_bytes(st.localSize!)}'}. '
                            'It stays even if Me is uninstalled.',
            style: Txt.sans(13, color: error ? _BackupCard._red : Tone.sub, height: 1.5),
          ),
          if (st.localOn) ...[
            const SizedBox(height: 14),
            BigButton(label: 'Save now', primary: false, onTap: busy ? null : onSave),
          ],
        ],
      ),
    );
  }
}
