import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// The shape every first-run step shares: an optional picture on top (a
/// live preview of your lines), a small caps line, a title, a few words,
/// what the step asks, and its buttons at the bottom.
class StepPage extends StatelessWidget {
  const StepPage({super.key, this.top, required this.caps, required this.title, this.sub, this.body = const [], this.bottom = const []});

  final Widget? top;
  final String caps;
  final String title;
  final String? sub;
  final List<Widget> body;
  final List<Widget> bottom;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ?top,
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(24, 20, 24, 16),
              children: [
                Text(caps, style: Txt.caps(color: Tone.amber, size: 11.5)),
                const SizedBox(height: 10),
                Text(title, style: Txt.serif(28, height: 1.2)),
                if (sub != null) ...[
                  const SizedBox(height: 8),
                  Text(sub!, style: Txt.sans(14.5, color: Tone.sub, height: 1.5)),
                ],
                const SizedBox(height: 20),
                ...body,
              ],
            ),
          ),
          if (bottom.isNotEmpty)
            Padding(
              padding: EdgeInsets.fromLTRB(24, 0, 24, 12 + MediaQuery.viewPaddingOf(context).bottom),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: bottom),
            ),
        ],
      );
}

/// A big tappable card: the choices on the family question.
class ChoiceCard extends StatelessWidget {
  const ChoiceCard({super.key, required this.icon, required this.title, this.sub, required this.onTap, this.on = false});

  final IconData icon;
  final String title;
  final String? sub;
  final VoidCallback onTap;
  final bool on;

  @override
  Widget build(BuildContext context) => Material(
        color: on ? Tone.amberWash : Tone.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: BorderSide(color: on ? Tone.warmEdge : Tone.edge)),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Icon(icon, size: 24, color: on ? Tone.amber : Tone.soft),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: Txt.sans(15.5, weight: FontWeight.w600)),
                      if (sub != null) ...[
                        const SizedBox(height: 3),
                        Text(sub!, style: Txt.sans(13, color: Tone.sub, height: 1.4)),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}

/// A numbered step in a short how-to.
class HowStep extends StatelessWidget {
  const HowStep({super.key, required this.n, required this.text});

  final int n;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 24,
              height: 24,
              alignment: Alignment.center,
              decoration: const BoxDecoration(color: Tone.amberWash, shape: BoxShape.circle),
              child: Text('$n', style: Txt.sans(12, color: Tone.amber, weight: FontWeight.w700)),
            ),
            const SizedBox(width: 12),
            Expanded(child: Padding(padding: const EdgeInsets.only(top: 2), child: Text(text, style: Txt.sans(15, height: 1.45)))),
          ],
        ),
      );
}
