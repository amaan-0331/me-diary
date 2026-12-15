import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:self_updater/self_updater.dart';

import '../diary/theme.dart';
import '../telemetry/telemetry.dart';
import 'updater.dart';

bool _askedThisLaunch = false;

/// At startup (once per launch): if there's an update, open the update sheet. A new APK wins
/// over a patch: the patch would be for the version being replaced.
Future<void> offerUpdates(BuildContext context) async {
  if (_askedThisLaunch) return;
  _askedThisLaunch = true;
  final u = updater;
  final took = Stopwatch()..start();
  await u.check();
  Telemetry.timing('net.update_check', took.elapsedMilliseconds, tags: {'found': u.hasUpdate ? 'yes' : 'no'});
  if (context.mounted && u.hasUpdate) await showUpdateSheet(context);
}

/// The update sheet: asks, then shows the download and install (or patch and restart) until
/// Android takes over. Only Later, Close or the update itself closes it.
Future<void> showUpdateSheet(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      isDismissible: false,
      enableDrag: false,
      builder: (_) => const UpdateSheet(),
    );

/// In diary settings while an update is waiting (after "Later"); opens the update sheet.
class UpdateRow extends StatelessWidget {
  const UpdateRow({super.key});

  @override
  Widget build(BuildContext context) {
    final u = updater;
    return ListenableBuilder(
      listenable: u,
      builder: (context, _) {
        if (!u.hasUpdate) return const SizedBox.shrink();
        final r = u.release;
        return Padding(
          padding: const EdgeInsets.only(bottom: 24),
          child: Material(
            color: Tone.amberWash,
            borderRadius: BorderRadius.circular(18),
            child: InkWell(
              borderRadius: BorderRadius.circular(18),
              onTap: () => showUpdateSheet(context),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                child: Row(
                  children: [
                    const Icon(FluentIcons.arrow_clockwise_24_regular, color: Tone.amber, size: 22),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(r != null ? 'Update to Me ${r.version}' : 'A quick fix is ready', style: Txt.sans(15, weight: FontWeight.w600)),
                          const SizedBox(height: 2),
                          Text('See what’s new', style: Txt.sans(13, color: Tone.sub)),
                        ],
                      ),
                    ),
                    const Icon(FluentIcons.chevron_right_20_regular, color: Tone.sub, size: 20),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class UpdateSheet extends StatelessWidget {
  const UpdateSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final u = updater;
    return ListenableBuilder(
      listenable: u,
      builder: (context, _) {
        final r = u.release;
        final changes = u.changes;
        final fallback = r != null ? 'Improvements and fixes.' : 'A small fix for this version of Me.';
        return PopScope(
          canPop: !u.busy && u.phase != UpdatePhase.confirming,
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(22, 24, 22, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(r != null ? 'NEW VERSION' : 'UPDATE READY', style: Txt.caps()),
                  const SizedBox(height: 4),
                  Text(r != null ? 'Me ${r.version}' : 'A quick fix', style: Txt.serif(30, height: 1.2)),
                  const SizedBox(height: 18),
                  if (changes.isNotEmpty)
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 280),
                      child: SingleChildScrollView(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final (i, c) in changes.indexed) ...[
                              // One change is what the title already names; more get their own.
                              if (changes.length > 1)
                                Padding(
                                  padding: EdgeInsets.only(top: i == 0 ? 0 : 8, bottom: 8),
                                  child: Text('Me ${c.title}'.toUpperCase(), style: Txt.caps(size: 11.5)),
                                ),
                              if (c.lines.isEmpty) _Note(fallback) else for (final l in c.lines) _Note(l),
                            ],
                          ],
                        ),
                      ),
                    )
                  else
                    _Note(fallback),
                  const SizedBox(height: 6),
                  Text(
                    [
                      if (u.version != null) 'You have ${u.label}',
                      if (r == null)
                        'Me restarts to finish'
                      else if (u.silent)
                        'Me closes, updates and opens again'
                      else
                        'Android asks you to confirm, then Me opens again',
                    ].join(' · '),
                    style: Txt.sans(12.5, color: Tone.sub, height: 1.35),
                  ),
                  const SizedBox(height: 20),
                  AnimatedSize(
                    duration: const Duration(milliseconds: 280),
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.topCenter,
                    child: _Footer(u: u),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Buttons while asking, a progress bar while it runs, and a way out when it stops.
class _Footer extends StatelessWidget {
  const _Footer({required this.u});

  final SelfUpdater u;

  @override
  Widget build(BuildContext context) {
    void close() => Navigator.of(context).pop();
    void go() => u.release != null ? u.install() : u.applyPatch();

    Widget buttons(String no, String yes) => Row(
          children: [
            Expanded(
              child: SizedBox(
                height: 50,
                child: TextButton(
                  onPressed: close,
                  style: TextButton.styleFrom(foregroundColor: Tone.text, shape: const StadiumBorder()),
                  child: Text(no),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 2,
              child: SizedBox(
                height: 50,
                child: FilledButton(
                  onPressed: go,
                  style: FilledButton.styleFrom(shape: const StadiumBorder(), textStyle: Txt.sans(15, weight: FontWeight.w600)),
                  child: Text(yes),
                ),
              ),
            ),
          ],
        );

    Widget message(String text, {Color color = Tone.text}) => Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Text(text, style: Txt.sans(14, color: color, height: 1.35)),
        );

    return switch (u.phase) {
      UpdatePhase.idle || UpdatePhase.checking => buttons('Later', 'Update'),
      UpdatePhase.needsPermission => Column(children: [
          message('Turn on "Allow from this source" for Me, come back, then tap Continue.'),
          buttons('Close', 'Continue'),
        ]),
      UpdatePhase.failed => Column(children: [
          message(u.error ?? 'Something went wrong.', color: Theme.of(context).colorScheme.error),
          buttons('Close', 'Try again'),
        ]),
      _ => _Progress(u: u),
    };
  }
}

class _Progress extends StatelessWidget {
  const _Progress({required this.u});

  final SelfUpdater u;

  @override
  Widget build(BuildContext context) {
    final downloading = u.phase == UpdatePhase.downloading;
    final label = switch (u.phase) {
      UpdatePhase.downloading => 'Downloading',
      UpdatePhase.installing => 'Installing · Me closes and opens again',
      UpdatePhase.confirming => 'Tap Update on Android\'s screen',
      UpdatePhase.patching => 'Updating · Me restarts in a moment',
      _ => 'Working',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Text(label, style: Txt.sans(14, weight: FontWeight.w600))),
            if (downloading) Text('${((u.progress ?? 0) * 100).round()}%', style: Txt.sans(14, color: Tone.sub)),
          ],
        ),
        const SizedBox(height: 12),
        LinearProgressIndicator(
          value: downloading ? u.progress : null,
          minHeight: 8,
          backgroundColor: Tone.raised,
          borderRadius: BorderRadius.circular(4),
        ),
        const SizedBox(height: 8),
      ],
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final body = text.startsWith('• ') ? text.substring(2) : text;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            margin: const EdgeInsets.only(top: 8, right: 12),
            width: 5,
            height: 5,
            decoration: const BoxDecoration(color: Tone.amber, shape: BoxShape.circle),
          ),
          Expanded(child: Text(body, style: Txt.sans(14.5, height: 1.45))),
        ],
      ),
    );
  }
}
