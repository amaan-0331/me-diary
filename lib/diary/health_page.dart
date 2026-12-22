import 'dart:async';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../telemetry/telemetry.dart';
import 'sheets.dart';
import 'theme.dart';
import 'widgets.dart';

/// Phone health: what the reports see, shown on the phone itself. Memory,
/// heat, smoothness, the heaviest screens, recent problems and AI runs, and
/// the report ID, so "it's slow" can come with numbers.
class HealthPage extends StatefulWidget {
  const HealthPage({super.key});

  // Not "/diary/health": Sentry's health-check filter drops anything named like that.
  static Route<void> route() => diaryRoute((_) => const HealthPage(), name: '/diary/phone-health');

  @override
  State<HealthPage> createState() => _HealthPageState();
}

class _HealthPageState extends State<HealthPage> {
  Vitals? _now;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _read();
    _tick = Timer.periodic(const Duration(seconds: 2), (_) => _read());
  }

  Future<void> _read() async {
    final v = await Vitals.read(pss: true);
    if (mounted) setState(() => _now = v);
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _tell() async {
    final sent = await showSheet<bool>(context, const _TellSheet());
    if (sent == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(sent ? 'Sent. Thank you.' : 'Kept on this phone: reports are off.')));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
            child: Row(
              children: [
                RoundButton(icon: FluentIcons.arrow_left_24_regular, label: 'Back', onTap: () => Navigator.maybePop(context)),
                const SizedBox(width: 4),
                Flexible(
                  child: Text('Phone health', style: Txt.serif(24), overflow: TextOverflow.ellipsis),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListenableBuilder(
              listenable: HealthLog.instance,
              builder: (context, _) => ListView(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
                children: [
                  _caps('RIGHT NOW'),
                  _NowCard(v: _now),
                  const SizedBox(height: 24),
                  _caps('SINCE THE APP OPENED'),
                  // These three aren't const, so they're built again each time the log changes.
                  _Smoothness(),
                  if (HealthLog.instance.screenRss.isNotEmpty) ...[const SizedBox(height: 24), _caps('HEAVIEST SCREENS'), _Screens()],
                  const SizedBox(height: 24),
                  _caps('RECENTLY'),
                  _Recent(),
                  const SizedBox(height: 24),
                  _caps('REPORTS'),
                  _Reports(onTell: _tell),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

Widget _caps(String s) => Padding(
  padding: const EdgeInsets.only(bottom: 8),
  child: Text(s, style: Txt.caps(color: Tone.faint, size: 12)),
);

String _mb(int? b) {
  if (b == null) return '–';
  final mb = b / (1 << 20);
  return mb >= 1024 ? '${(mb / 1024).toStringAsFixed(1)} GB' : '${mb.round()} MB';
}

class _Card extends StatelessWidget {
  const _Card({required this.child, this.padding = const EdgeInsets.all(16)});

  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Container(
    padding: padding,
    decoration: BoxDecoration(color: Tone.card, borderRadius: BorderRadius.circular(18)),
    child: child,
  );
}

/// Memory, heat, battery and space, now.
class _NowCard extends StatelessWidget {
  const _NowCard({required this.v});

  final Vitals? v;

  @override
  Widget build(BuildContext context) {
    final v = this.v;
    if (v == null) {
      return const _Card(
        child: SizedBox(height: 120, child: Center(child: CircularProgressIndicator(strokeWidth: 2))),
      );
    }
    final total = v.phoneTotal, free = v.phoneFree;
    final used = total != null && free != null && total > 0 ? (total - free) / total : null;
    final appShare = total != null && total > 0 ? v.rss / total : null;
    final hot = (v.thermal ?? 0) >= 2;
    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(_mb(v.rss), style: Txt.serif(30, height: 1.1)),
              const SizedBox(width: 8),
              Flexible(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text('used by the app · most ${_mb(v.maxRss)}', style: Txt.sans(13, color: Tone.sub)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (used != null) ...[
            // The phone's memory: the app's part in amber, everything else's in grey.
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: SizedBox(
                height: 8,
                child: LayoutBuilder(
                  builder: (context, c) => Stack(
                    children: [
                      const Positioned.fill(child: ColoredBox(color: Tone.edge)),
                      Positioned(
                        left: 0,
                        top: 0,
                        bottom: 0,
                        width: c.maxWidth * used.clamp(0, 1),
                        child: const ColoredBox(color: Tone.dim),
                      ),
                      Positioned(
                        left: 0,
                        top: 0,
                        bottom: 0,
                        width: c.maxWidth * (appShare ?? 0).clamp(0, 1),
                        child: const ColoredBox(color: Tone.amber),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Phone: ${_mb(free)} free of ${_mb(total)}${v.low ? ' · low, Android is closing apps' : ''}',
              style: Txt.sans(12.5, color: v.low ? Tone.amber : Tone.faint),
            ),
            const SizedBox(height: 14),
          ],
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (v.pss != null) _Chip(FluentIcons.ram_20_regular, 'Fair share ${_mb(v.pss)}'),
              if (v.nativeHeap != null) _Chip(FluentIcons.data_usage_20_regular, 'Native ${_mb(v.nativeHeap)}'),
              _Chip(FluentIcons.temperature_20_regular, v.thermal == null ? 'Heat –' : 'Heat: ${v.thermalName}', warn: hot),
              if (v.battery != null)
                _Chip(FluentIcons.battery_5_20_regular, '${v.battery}%${v.charging ? ' · charging' : ''}${v.powerSave ? ' · saver' : ''}', warn: v.powerSave),
              if (v.diskFree != null) _Chip(FluentIcons.storage_20_regular, '${_mb(v.diskFree)} free space'),
            ],
          ),
          if (hot || v.powerSave) ...[
            const SizedBox(height: 10),
            Text(
              hot ? 'The phone is warm and slowing itself down: AI replies will be slower for now.' : 'Battery saver slows the phone down: AI replies will be slower.',
              style: Txt.sans(12.5, color: Tone.sub, height: 1.45),
            ),
          ],
        ],
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip(this.icon, this.label, {this.warn = false});

  final IconData icon;
  final String label;
  final bool warn;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    decoration: BoxDecoration(color: warn ? Tone.amberWash : Tone.raised, borderRadius: BorderRadius.circular(20)),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: warn ? Tone.amber : Tone.sub),
        const SizedBox(width: 6),
        Text(label, style: Txt.sans(12.5, color: warn ? Tone.amber : Tone.soft)),
      ],
    ),
  );
}

/// How smoothly the app has drawn since it opened.
class _Smoothness extends StatelessWidget {
  const _Smoothness();

  @override
  Widget build(BuildContext context) {
    final h = HealthLog.instance;
    final smooth = h.frames == 0 ? null : (h.frames - h.slow - h.frozen) / h.frames * 100;
    return _Card(
      child: Row(
        children: [
          Expanded(child: _Stat(smooth == null ? '–' : '${smooth.toStringAsFixed(smooth >= 99.5 ? 1 : 0)}%', 'smooth frames')),
          Expanded(child: _Stat('${h.slow}', 'slow')),
          Expanded(child: _Stat('${h.frozen}', 'frozen', warn: h.frozen > 0)),
        ],
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat(this.value, this.label, {this.warn = false});

  final String value;
  final String label;
  final bool warn;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(value, style: Txt.serif(22, height: 1.2, color: warn ? Tone.amber : Tone.text)),
      Text(label, style: Txt.sans(12.5, color: Tone.faint)),
    ],
  );
}

/// The app's screens by the most memory seen on each.
class _Screens extends StatelessWidget {
  const _Screens();

  @override
  Widget build(BuildContext context) {
    final h = HealthLog.instance;
    final list = h.screenRss.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final top = list.take(6).toList();
    final most = top.first.value;
    return _Card(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        children: [
          for (final e in top)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  SizedBox(
                    width: 120,
                    child: Text(screenName(e.key), style: Txt.sans(14), overflow: TextOverflow.ellipsis),
                  ),
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(3),
                      child: LinearProgressIndicator(value: e.value / most, minHeight: 6, color: Tone.amber, backgroundColor: Tone.edge),
                    ),
                  ),
                  const SizedBox(width: 10),
                  SizedBox(
                    width: 64,
                    child: Text(
                      _mb(e.value),
                      textAlign: TextAlign.right,
                      style: Txt.sans(13, color: Tone.sub),
                    ),
                  ),
                ],
              ),
            ),
          if ((h.screenSlow.values.fold(0, (a, b) => a + b)) > 0) ...[
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Most slow frames: ${screenName((h.screenSlow.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).first.key)}',
                style: Txt.sans(12.5, color: Tone.faint),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// A screen's name as people know it.
String screenName(String route) => switch (route) {
  '/diary/today' => 'Diary',
  '/diary/life' => 'Life',
  '/diary/browse' => 'Browse',
  '/diary/valley' => 'The valley',
  '/diary/valley/intro' => 'The valley’s introduction',
  '/diary/welcome' => 'Welcome',
  '/diary/write' => 'Writing',
  '/diary/entry' => 'An entry',
  '/diary/photo' => 'A photo',
  '/diary/person' => 'A person',
  '/diary/person/edit' => 'Editing a person',
  '/diary/person/connect' => 'Adding a connection',
  '/diary/settings' => 'Settings',
  '/diary/phone-health' => 'Phone health',
  '/diary/ai' => 'AI setup',
  '/diary/talk' => 'Talk it through',
  '/diary/talk/models' => 'Choosing a model',
  final r when r.startsWith('/diary/people') => 'People',
  final r => r,
};

/// Recent problems, AI runs and downloads, newest first.
class _Recent extends StatelessWidget {
  const _Recent();

  @override
  Widget build(BuildContext context) {
    final items = HealthLog.instance.items.take(15).toList();
    if (items.isEmpty) {
      return _Card(
        child: Text('Nothing yet. AI runs, downloads and anything that goes wrong show up here.', style: Txt.sans(13.5, color: Tone.sub, height: 1.5)),
      );
    }
    return _Card(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
      child: Column(
        children: [
          for (final i in items)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Icon(_icon(i.kind), size: 18, color: i.kind == 'error' || i.kind == 'memory' ? Tone.amber : Tone.sub),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          i.title,
                          style: Txt.sans(14, weight: FontWeight.w500),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (i.detail != null)
                          Text(
                            i.detail!,
                            style: Txt.sans(12.5, color: Tone.sub, height: 1.4),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(_ago(i.at), style: Txt.sans(12, color: Tone.faint)),
                ],
              ),
            ),
        ],
      ),
    );
  }

  static IconData _icon(String kind) => switch (kind) {
    'error' => FluentIcons.error_circle_20_regular,
    'warning' => FluentIcons.warning_20_regular,
    'memory' => FluentIcons.ram_20_regular,
    'ai' => FluentIcons.sparkle_20_regular,
    'note' => FluentIcons.note_20_regular,
    _ => FluentIcons.top_speed_20_regular,
  };

  static String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return 'now';
    if (d.inHours < 1) return '${d.inMinutes} min';
    if (d.inDays < 1) return '${d.inHours} h';
    return '${d.inDays} d';
  }
}

/// Whether reports go out, this phone's report ID, and a way to say what
/// happened.
class _Reports extends StatelessWidget {
  const _Reports({required this.onTell});

  final VoidCallback onTell;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: Telemetry.on,
    builder: (context, on, _) => _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            !on
                ? 'Reports are off. What you see here stays on this phone.'
                : Telemetry.sending
                ? 'Crash and speed reports go to the developer. Never your words, people, places or photos.'
                : 'Reports are on, and start with the app’s next release build.',
            style: Txt.sans(13.5, color: Tone.sub, height: 1.5),
          ),
          if (Telemetry.id.isNotEmpty) ...[
            const SizedBox(height: 12),
            InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () {
                Clipboard.setData(ClipboardData(text: Telemetry.id));
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Report ID copied')));
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    Text('Report ID ', style: Txt.sans(14, color: Tone.sub)),
                    Text(Telemetry.id, style: Txt.sans(15, weight: FontWeight.w600, spacing: 1.2)),
                    const SizedBox(width: 8),
                    const Icon(FluentIcons.copy_20_regular, size: 18, color: Tone.faint),
                  ],
                ),
              ),
            ),
            Text('Share it with the developer so they can find this phone’s reports.', style: Txt.sans(12.5, color: Tone.faint, height: 1.4)),
          ],
          const SizedBox(height: 14),
          BigButton(label: 'Tell the developer something', primary: false, icon: FluentIcons.chat_20_regular, onTap: onTell),
          const SizedBox(height: 4),
          // Test builds only (--dart-define=SENTRY_ENVIRONMENT=test): an error nobody catches, to
          // check reports reach Sentry the way a real one would.
          if (const String.fromEnvironment('SENTRY_ENVIRONMENT') == 'test')
            TextButton(
              onPressed: () => throw StateError('Test error from the diary app: checking reports reach Sentry'),
              child: Text('Send a test error', style: Txt.sans(14, color: Tone.amber)),
            ),
          TextButton(
            onPressed: HealthLog.instance.clear,
            child: Text('Clear this page', style: Txt.sans(14, color: Tone.sub)),
          ),
        ],
      ),
    ),
  );
}

/// What felt off, in your words: sent with this phone's recent reports.
class _TellSheet extends StatefulWidget {
  const _TellSheet();

  @override
  State<_TellSheet> createState() => _TellSheetState();
}

class _TellSheetState extends State<_TellSheet> {
  final _text = TextEditingController();
  var _sending = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    setState(() => _sending = true);
    final sent = await Telemetry.feedback(_text.text.trim());
    if (mounted) Navigator.pop(context, sent);
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const SheetHandle(),
      sheetTitle('What happened?', 'Slow, stuck, or something odd. Only what you type here is sent, with this phone’s report ID.'),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: Tone.card,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Tone.edge),
          ),
          child: TextField(
            controller: _text,
            autofocus: true,
            minLines: 3,
            maxLines: 6,
            textCapitalization: TextCapitalization.sentences,
            style: Txt.sans(15, height: 1.45),
            decoration: InputDecoration(
              border: InputBorder.none,
              hintText: 'Talk it through took ages to start…',
              hintStyle: Txt.sans(15, color: Tone.faint),
            ),
            onChanged: (_) => setState(() {}),
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: BigButton(label: _sending ? 'Sending…' : 'Send', onTap: _text.text.trim().isEmpty || _sending ? null : _send),
      ),
    ],
  );
}
