import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../handoff.dart';
import '../theme.dart';

/// The chat apps on this phone, a button each, and "Another app" for the
/// share sheet: [onTap] gets the app's package, or null.
class AssistantApps extends StatelessWidget {
  const AssistantApps({super.key, required this.apps, required this.onTap});

  final List<String> apps;
  final ValueChanged<String?> onTap;

  @override
  Widget build(BuildContext context) => Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final app in apps) _AppButton(name: Handoff.assistants[app]!, onTap: () => onTap(app)),
          _AppButton(name: apps.isEmpty ? 'Choose an app' : 'Another app', other: true, onTap: () => onTap(null)),
        ],
      );
}

class _AppButton extends StatelessWidget {
  const _AppButton({required this.name, required this.onTap, this.other = false});

  final String name;
  final VoidCallback onTap;
  final bool other;

  @override
  Widget build(BuildContext context) => Material(
        color: Tone.card,
        shape: const StadiumBorder(side: BorderSide(color: Tone.edge)),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(6, 6, 14, 6),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Container(
                width: 26,
                height: 26,
                alignment: Alignment.center,
                decoration: const BoxDecoration(color: Tone.raised, shape: BoxShape.circle),
                child: other
                    ? const Icon(FluentIcons.add_16_regular, size: 15, color: Tone.soft)
                    : Text(name[0], style: Txt.sans(13, weight: FontWeight.w700, color: Tone.amber)),
              ),
              const SizedBox(width: 8),
              Text(name, style: Txt.sans(14, weight: FontWeight.w500)),
            ]),
          ),
        ),
      );
}
