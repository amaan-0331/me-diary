import 'dart:math' as math;

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import '../widgets.dart';
import 'ai.dart' show ModelState;
import 'ember.dart';
import 'talk_ai.dart';
import 'talk_models.dart';
import 'talk_page.dart';

const _good = Color(0xFF6FD3B8);
const _bad = Color(0xFFF2766B);

Color fitColor(Fit f) => switch (f) {
  Fit.good => _good,
  Fit.slow => Tone.amber,
  Fit.room || Fit.no => _bad,
};

/// Choosing the model you talk to: a few, with what each is like and
/// whether this phone can run it.
class TalkModelsPage extends StatefulWidget {
  const TalkModelsPage({super.key, this.thenTalk = true});

  /// Once a model is ready, offer to start talking.
  final bool thenTalk;

  static Route<void> route({bool thenTalk = true}) => diaryRoute((_) => TalkModelsPage(thenTalk: thenTalk), name: '/diary/talk/models');

  @override
  State<TalkModelsPage> createState() => _TalkModelsPageState();
}

class _TalkModelsPageState extends State<TalkModelsPage> {
  @override
  void initState() {
    super.initState();
    TalkAi.instance.refreshDevice();
  }

  Future<void> _remove(TalkModel m) async {
    final ok = await confirm(context, title: 'Remove ${m.name}?', body: 'Frees ${sizeLabel(m.bytes)}. Your talks stay. You can download it again.', action: 'Remove');
    if (ok) await TalkAi.instance.remove();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      bottom: false,
      child: ListenableBuilder(
        listenable: TalkAi.instance,
        builder: (context, _) {
          final ai = TalkAi.instance;
          final d = ai.device;
          return CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                  child: Row(
                    children: [RoundButton(icon: FluentIcons.arrow_left_24_regular, label: 'Back', onTap: () => Navigator.maybePop(context))],
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
                sliver: SliverList.list(
                  children: [
                    Text('TALK IT THROUGH', style: Txt.caps(color: Tone.amber, size: 11.5)),
                    const SizedBox(height: 10),
                    Text('Choose a model', style: Txt.serif(30, height: 1.15)),
                    const SizedBox(height: 8),
                    Text('It runs only on this phone. Your words never leave it.', style: Txt.sans(14.5, color: Tone.sub, height: 1.5)),
                    if (d != null) ...[const SizedBox(height: 16), _PhoneLine(d)],
                    const SizedBox(height: 22),
                  ],
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                sliver: SliverList.separated(
                  itemCount: TalkAi.models.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 14),
                  itemBuilder: (context, i) =>
                      _ModelCard(TalkAi.models[i], onRemove: _remove, onTalk: widget.thenTalk ? () => Navigator.pushReplacement(context, TalkPage.route()) : null),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(28, 20, 28, 24 + MediaQuery.viewPaddingOf(context).bottom),
                  child: Text(
                    'Downloaded from Hugging Face and checked before it’s used. It’s an AI to talk things through with, not a person and not a therapist.',
                    style: Txt.sans(12.5, color: Tone.faint, height: 1.55),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    ),
  );
}

/// "Galaxy A55 · 8 GB RAM · 41 GB free".
class _PhoneLine extends StatelessWidget {
  const _PhoneLine(this.d);

  final Device d;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      const Icon(FluentIcons.phone_20_regular, size: 18, color: Tone.faint),
      const SizedBox(width: 8),
      Expanded(
        child: Text(
          [if (d.name.trim().isNotEmpty) d.name.trim(), '${d.ramSold} GB RAM', '${d.free >= 10e9 ? '${(d.free / 1e9).round()} GB' : sizeLabel(d.free)} free'].join(' · '),
          style: Txt.sans(13, color: Tone.faint),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    ],
  );
}

class _ModelCard extends StatelessWidget {
  const _ModelCard(this.m, {required this.onRemove, this.onTalk});

  final TalkModel m;
  final ValueChanged<TalkModel> onRemove;
  final VoidCallback? onTalk;

  @override
  Widget build(BuildContext context) {
    final ai = TalkAi.instance;
    final chosen = ai.chosen?.id == m.id;
    final inUse = chosen && ai.ready;
    final downloading = chosen && ai.state == ModelState.downloading;
    final failed = chosen && ai.state == ModelState.failed;
    final fit = ai.fit(m);
    final blocked = fit == Fit.no || fit == Fit.room;

    Widget action;
    if (inUse) {
      action = Row(
        children: [
          Expanded(
            child: Semantics(
              container: true,
              child: BigButton(label: onTalk != null ? 'Start talking' : 'In use', icon: FluentIcons.chat_sparkle_20_regular, onTap: onTalk),
            ),
          ),
          const SizedBox(width: 8),
          Semantics(
            container: true,
            child: RoundButton(icon: FluentIcons.delete_20_regular, label: 'Remove ${m.name}', color: Tone.sub, onTap: () => onRemove(m)),
          ),
        ],
      );
    } else if (downloading) {
      action = _Downloading(progress: ai.progress, bytes: m.bytes, onStop: ai.stopDownload);
    } else {
      action = BigButton(
        label: failed ? 'Try again' : '${ai.ready ? 'Switch' : 'Download'} · ${sizeLabel(m.bytes)}',
        icon: failed ? FluentIcons.arrow_clockwise_20_regular : FluentIcons.arrow_download_20_regular,
        primary: m.recommended || failed || chosen,
        onTap: blocked ? null : () => ai.choose(m),
      );
    }

    final body = Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(m.name, style: Txt.serif(22, height: 1.2)),
                    const SizedBox(height: 3),
                    Text(m.maker.toUpperCase(), style: Txt.caps(color: Tone.faint, size: 10.5)),
                  ],
                ),
              ),
              if (m.recommended) const _Badge('Recommended'),
              if (inUse && !m.recommended) const _Badge('In use'),
            ],
          ),
          const SizedBox(height: 12),
          Text(m.line, style: Txt.sans(15.5, height: 1.4)),
          const SizedBox(height: 10),
          for (final p in m.points)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                children: [
                  Container(
                    width: 4,
                    height: 4,
                    decoration: const BoxDecoration(color: Tone.dim, shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(p, style: Txt.sans(13.5, color: Tone.sub)),
                  ),
                ],
              ),
            ),
          if (m.warning != null) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              decoration: BoxDecoration(
                color: _bad.withValues(alpha: .08),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: _bad.withValues(alpha: .25)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(FluentIcons.warning_16_regular, size: 16, color: _bad),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(m.warning!, style: Txt.sans(13, color: Tone.soft, height: 1.45)),
                  ),
                ],
              ),
            ),
          ],
          if (fit != null) ...[const SizedBox(height: 16), _FitMeter(m: m, fit: fit, device: ai.device!)],
          const SizedBox(height: 16),
          // Its own button for screen readers, not folded into the card's text.
          Semantics(container: true, child: action),
        ],
      ),
    );

    return AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        color: Tone.card,
        border: chosen ? null : Border.all(color: Tone.edge),
        boxShadow: chosen ? [BoxShadow(color: Tone.amber.withValues(alpha: .10), blurRadius: 30, spreadRadius: 1)] : null,
      ),
      foregroundDecoration: chosen ? const _GlowBorder() : null,
      child: Semantics(container: true, child: body),
    );
  }
}

/// The AI's colours round a chosen card.
class _GlowBorder extends Decoration {
  const _GlowBorder();

  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) => _GlowBorderPainter();
}

class _GlowBorderPainter extends BoxPainter {
  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) {
    final rect = offset & configuration.size!;
    final r = RRect.fromRectAndRadius(rect.deflate(.75), const Radius.circular(24));
    canvas.drawRRect(
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..shader = const SweepGradient(
          colors: [Tone.amber, emberRose, emberViolet, Tone.edge, Tone.edge, Tone.amber],
          stops: [0, .12, .26, .45, .82, 1],
          transform: GradientRotation(-math.pi / 2),
        ).createShader(rect),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge(this.label);

  final String label;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(20),
      gradient: LinearGradient(colors: [Tone.amber.withValues(alpha: .18), emberRose.withValues(alpha: .14), emberViolet.withValues(alpha: .16)]),
      border: Border.all(color: Tone.warmEdge),
    ),
    child: Text(
      label,
      style: Txt.sans(11.5, color: Tone.amber, weight: FontWeight.w600),
    ),
  );
}

/// How well this phone runs it: a bar that fills as the phone's memory
/// covers what the model wants, and the verdict.
class _FitMeter extends StatelessWidget {
  const _FitMeter({required this.m, required this.fit, required this.device});

  final TalkModel m;
  final Fit fit;
  final Device device;

  @override
  Widget build(BuildContext context) {
    final color = fitColor(fit);
    final fill = fit == Fit.room ? 1.0 : (device.ramGb / m.goodRam).clamp(.08, 1.0);
    final note = switch (fit) {
      Fit.good => 'Fits your phone',
      Fit.slow => 'Replies come slower',
      Fit.room => 'Needs ${sizeLabel(m.needs)} free',
      Fit.no => 'Needs about ${m.minRam.ceil()} GB memory',
    };
    return Semantics(
      label: '${fit.label}. $note',
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: color,
                  shape: BoxShape.circle,
                  boxShadow: [BoxShadow(color: color.withValues(alpha: .6), blurRadius: 8)],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                fit.label,
                style: Txt.sans(13.5, color: color, weight: FontWeight.w600),
              ),
              const Spacer(),
              Text(note, style: Txt.sans(12.5, color: Tone.faint)),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: SizedBox(
              height: 5,
              child: Stack(
                children: [
                  const Positioned.fill(child: ColoredBox(color: Tone.raised)),
                  Positioned.fill(
                    child: FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: fill,
                      child: DecoratedBox(
                        decoration: BoxDecoration(gradient: LinearGradient(colors: [color.withValues(alpha: .45), color])),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A download on its way: how far, and Stop.
class _Downloading extends StatelessWidget {
  const _Downloading({required this.progress, required this.bytes, required this.onStop});

  final double progress;
  final int bytes;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) => Container(
    height: 52,
    decoration: BoxDecoration(borderRadius: BorderRadius.circular(26), color: Tone.raised),
    clipBehavior: Clip.antiAlias,
    child: Stack(
      children: [
        // The card fills with the AI's colours as it comes.
        Positioned.fill(
          child: FractionallySizedBox(
            alignment: Alignment.centerLeft,
            widthFactor: progress.clamp(.02, 1.0),
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(colors: [Tone.amber.withValues(alpha: .35), emberRose.withValues(alpha: .30), emberViolet.withValues(alpha: .30)]),
              ),
            ),
          ),
        ),
        Row(
          children: [
            const SizedBox(width: 20),
            Expanded(
              child: Text(
                '${(progress * 100).floor()}% of ${sizeLabel(bytes)}',
                style: Txt.sans(14.5, weight: FontWeight.w600),
                semanticsLabel: 'Downloading, ${(progress * 100).floor()} percent',
              ),
            ),
            TextButton(
              onPressed: onStop,
              child: Text(
                'Stop',
                style: Txt.sans(14, color: Tone.soft, weight: FontWeight.w500),
              ),
            ),
            const SizedBox(width: 8),
          ],
        ),
      ],
    ),
  );
}
