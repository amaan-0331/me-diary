import 'dart:io';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:material_ui/material_ui.dart';

import 'feeling.dart';
import 'model.dart';
import 'store.dart';
import 'theme.dart';

// Dates and times ---------------------------------------------------------

String clock(BuildContext context, int minute) {
  final h = minute ~/ 60, m = (minute % 60).toString().padLeft(2, '0');
  if (MediaQuery.alwaysUse24HourFormatOf(context)) return '${h.toString().padLeft(2, '0')}:$m';
  return '${h % 12 == 0 ? 12 : h % 12}:$m ${h < 12 ? 'am' : 'pm'}';
}

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

/// "Today", "Yesterday", "Friday" (this week), else the date.
String relativeDay(FuzzyDate date, {DateTime? now}) {
  final d = date.date;
  if (d == null) return date.label;
  final today = _day(now ?? DateTime.now());
  final ago = today.difference(d).inDays;
  if (ago == 0) return 'Today';
  if (ago == 1) return 'Yesterday';
  if (ago > 1 && ago < 7) return weekdayName(d);
  return date.label;
}

/// "Yesterday · 10:12 pm", "Mid 2014".
String entryWhen(BuildContext context, Entry e, {String sep = ' · '}) {
  final day = relativeDay(e.date);
  final m = e.minute;
  return m == null || e.date.day == null ? day : '$day$sep${clock(context, m)}';
}

String yearsAgo(int n) => n == 1 ? '1 year ago' : '$n years ago';

// Small pieces ------------------------------------------------------------

class Dot extends StatelessWidget {
  const Dot(this.color, {super.key, this.size = 8, this.glow = false});

  final Color color;
  final double size;
  final bool glow;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          boxShadow: glow ? [BoxShadow(color: color.withValues(alpha: .4), blurRadius: 8)] : null,
        ),
      );
}

/// A round 44 px icon button.
class RoundButton extends StatelessWidget {
  const RoundButton({super.key, required this.icon, required this.label, this.onTap, this.filled = false, this.color = Tone.text, this.size = 44});

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool filled;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: label,
        child: Material(
          color: filled ? Tone.card : Colors.transparent,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox(width: size, height: size, child: Icon(icon, size: 22, color: color)),
          ),
        ),
      );
}

/// The big rounded buttons at the bottom of sheets.
class BigButton extends StatelessWidget {
  const BigButton({super.key, required this.label, this.onTap, this.primary = true, this.icon});

  final String label;
  final VoidCallback? onTap;
  final bool primary;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final off = onTap == null;
    final bg = primary ? (off ? Tone.edge : Tone.amber) : Colors.transparent;
    final fg = primary ? (off ? Tone.faint : Tone.onAmber) : (off ? Tone.faint : Tone.text);
    return Semantics(
      button: true,
      enabled: !off,
      child: Material(
      color: bg,
      shape: StadiumBorder(side: primary ? BorderSide.none : const BorderSide(color: Tone.edge)),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: SizedBox(
          height: 52,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[Icon(icon, size: 20, color: fg), const SizedBox(width: 8)],
              Flexible(
                child: Text(label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Txt.sans(15, color: fg, weight: primary ? FontWeight.w600 : FontWeight.w500)),
              ),
            ],
          ),
        ),
      ),
      ),
    );
  }
}

/// A rounded pill: person chips, filters, the date on the write page.
class Pill extends StatelessWidget {
  const Pill({
    super.key,
    required this.child,
    this.onTap,
    this.filled = true,
    this.selected = false,
    this.height = 34,
    this.padding = const EdgeInsets.symmetric(horizontal: 14),
  });

  final Widget child;
  final VoidCallback? onTap;
  final bool filled;
  final bool selected;
  final double height;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Material(
        color: selected ? Tone.amberWash : (filled ? Tone.card : Colors.transparent),
        shape: StadiumBorder(side: selected ? const BorderSide(color: Tone.amber) : (filled ? BorderSide.none : const BorderSide(color: Tone.edge))),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Container(
            height: height,
            padding: padding,
            child: Align(
              widthFactor: 1,
              child: DefaultTextStyle.merge(
                style: Txt.sans(14, color: selected ? Tone.amber : Tone.text, weight: selected ? FontWeight.w600 : FontWeight.w400),
                child: IconTheme.merge(data: IconThemeData(color: selected ? Tone.amber : Tone.sub, size: 16), child: child),
              ),
            ),
          ),
        ),
      );
}

/// Someone's name in a list, with what you call them after it, faintly:
/// "Zainab  Zaiii". Lists are where you look people up, so they lead with
/// the proper name.
class NameAka extends StatelessWidget {
  const NameAka(this.name, this.aka, {super.key});

  final String name;
  final String? aka;

  @override
  Widget build(BuildContext context) => Text.rich(
        TextSpan(children: [
          TextSpan(text: name),
          if (aka != null) TextSpan(text: '  $aka', style: Txt.sans(14, color: Tone.sub, weight: FontWeight.w400)),
        ]),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Txt.sans(15, weight: FontWeight.w500),
      );
}

class PersonChip extends StatelessWidget {
  const PersonChip(this.person, {super.key, this.onTap, this.onRemove});

  final Person person;
  final VoidCallback? onTap;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) => Pill(
        onTap: onTap,
        padding: EdgeInsets.only(left: 12, right: onRemove == null ? 14 : 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Dot(person.color, size: 10),
            const SizedBox(width: 8),
            Text(person.called),
            if (onRemove != null)
              InkResponse(
                onTap: onRemove,
                radius: 16,
                child: const Padding(
                  padding: EdgeInsets.all(6),
                  child: Icon(FluentIcons.dismiss_12_regular, size: 13, color: Tone.faint),
                ),
              ),
          ],
        ),
      );
}

/// A small outlined chip with an icon and an × to remove it.
class InfoChip extends StatelessWidget {
  const InfoChip({super.key, required this.icon, required this.label, this.onTap, this.onRemove, this.color, this.lead});

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final VoidCallback? onRemove;
  final Color? color;

  /// Shown instead of the icon.
  final Widget? lead;

  @override
  Widget build(BuildContext context) => Material(
        color: Colors.transparent,
        shape: const StadiumBorder(side: BorderSide(color: Tone.edge)),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Container(
            height: 30,
            padding: EdgeInsets.only(left: 10, right: onRemove == null ? 12 : 2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                lead ?? Icon(icon, size: 16, color: color ?? Tone.sub),
                const SizedBox(width: 6),
                Text(label, style: Txt.sans(13, color: Tone.sub)),
                if (onRemove != null)
                  Semantics(
                    button: true,
                    label: 'Remove $label',
                    child: InkResponse(
                      onTap: onRemove,
                      radius: 14,
                      child: const SizedBox(width: 26, height: 30, child: Icon(FluentIcons.dismiss_12_regular, size: 12, color: Tone.faint)),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
}

/// The grey bar at the top of a sheet.
class SheetHandle extends StatelessWidget {
  const SheetHandle({super.key});

  @override
  Widget build(BuildContext context) => Center(
        child: Container(
          width: 40,
          height: 4,
          margin: const EdgeInsets.only(top: 10, bottom: 2),
          decoration: BoxDecoration(color: Tone.handle, borderRadius: BorderRadius.circular(2)),
        ),
      );
}

/// Three lines of different lengths: the Lines tab.
class LinesIcon extends StatelessWidget {
  const LinesIcon({super.key, this.color, this.size = 22});

  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: _LinesIconPainter(color ?? IconTheme.of(context).color ?? Tone.text));
}

class _LinesIconPainter extends CustomPainter {
  const _LinesIconPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24;
    final p = Paint()
      ..color = color
      ..strokeWidth = 1.8 * s
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(6 * s, 4 * s), Offset(6 * s, 20 * s), p);
    canvas.drawLine(Offset(12 * s, 8 * s), Offset(12 * s, 20 * s), p);
    canvas.drawLine(Offset(18 * s, 4 * s), Offset(18 * s, 14 * s), p);
  }

  @override
  bool shouldRepaint(_LinesIconPainter old) => old.color != color;
}

/// A photo from the diary's folder, cropped to fill.
class DiaryPhoto extends StatelessWidget {
  const DiaryPhoto(this.name, {super.key, this.radius = 14, this.width, this.height, this.cacheWidth = 600});

  final String name;
  final double radius;
  final double? width;
  final double? height;
  final int cacheWidth;

  @override
  Widget build(BuildContext context) {
    final store = DiaryScope.read(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Container(
        width: width,
        height: height,
        color: const Color(0xFF2A2620),
        child: Image.file(
          File(store.photo(name).path),
          fit: BoxFit.cover,
          cacheWidth: cacheWidth,
          errorBuilder: (_, _, _) => const Center(child: Icon(FluentIcons.image_off_24_regular, color: Color(0xFFC9BFAF))),
        ),
      ),
    );
  }
}

/// An entry in a list: when, the words, who was there.
class EntryTile extends StatelessWidget {
  const EntryTile(this.entry, {super.key, required this.onTap, this.lead, this.showWeather = true});

  final Entry entry;
  final VoidCallback onTap;

  /// A short label in a column on the left (the year, in "on this day").
  final String? lead;
  final bool showWeather;

  @override
  Widget build(BuildContext context) {
    final store = DiaryScope.read(context);
    final people = entry.people.map(store.person).whereType<Person>().toList();
    final text = entry.text.trim().isEmpty ? (entry.photos.isEmpty ? 'Nothing written' : 'A photo') : entry.text.trim();
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (lead == null)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              children: [
                // The time stays whole; the feeling gives way first.
                Text(entryWhen(context, entry), maxLines: 1, style: Txt.sans(13, color: Tone.sub)),
                const SizedBox(width: 12),
                Expanded(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      if (entry.feeling != null) Flexible(child: FeelingLabel(entry.feeling!)),
                      if (showWeather && entry.weather != null) Text('  ${entry.weather!.label()}', maxLines: 1, style: Txt.sans(13, color: Tone.sub)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: Text(text, maxLines: 4, overflow: TextOverflow.ellipsis, style: Txt.serif(16))),
            if (entry.photos.isNotEmpty) ...[
              const SizedBox(width: 12),
              DiaryPhoto(entry.photos.first, width: 52, height: 52, radius: 10, cacheWidth: 160),
            ],
          ],
        ),
        if (people.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Wrap(
              spacing: 12,
              runSpacing: 4,
              children: [
                for (final p in people)
                  Row(mainAxisSize: MainAxisSize.min, children: [Dot(p.color), const SizedBox(width: 6), Text(p.called, style: Txt.sans(13, color: Tone.sub))]),
              ],
            ),
          ),
      ],
    );
    return InkWell(
      onTap: onTap,
      child: Container(
        decoration: const BoxDecoration(border: Border(top: BorderSide(color: Tone.rule))),
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: lead == null
            ? body
            : Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 52,
                    child: Padding(padding: const EdgeInsets.only(top: 2), child: Text(lead!, style: Txt.sans(13, color: Tone.sub, weight: FontWeight.w600))),
                  ),
                  Expanded(child: body),
                ],
              ),
      ),
    );
  }
}

/// A search field on a dark well.
class SearchField extends StatelessWidget {
  const SearchField({super.key, required this.controller, required this.hint, this.onChanged, this.focusNode, this.height = 44, this.color = Tone.page, this.radius = 14});

  final TextEditingController controller;
  final String hint;
  final ValueChanged<String>? onChanged;
  final FocusNode? focusNode;
  final double height;
  final Color color;
  final double radius;

  @override
  Widget build(BuildContext context) => Container(
        height: height,
        padding: const EdgeInsets.only(left: 14, right: 4),
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(radius)),
        child: Row(
          children: [
            const Icon(FluentIcons.search_20_regular, size: 20, color: Tone.sub),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: controller,
                focusNode: focusNode,
                onChanged: onChanged,
                textInputAction: TextInputAction.search,
                style: Txt.sans(15),
                decoration: InputDecoration(isDense: true, hintText: hint, hintStyle: Txt.sans(15, color: Tone.faint)),
              ),
            ),
            ListenableBuilder(
              listenable: controller,
              builder: (context, _) => controller.text.isEmpty
                  ? const SizedBox(width: 10)
                  : IconButton(
                      tooltip: 'Clear',
                      icon: const Icon(FluentIcons.dismiss_circle_16_filled, size: 18, color: Tone.faint),
                      onPressed: () {
                        controller.clear();
                        onChanged?.call('');
                      },
                    ),
            ),
          ],
        ),
      );
}

Future<bool> confirm(BuildContext context, {required String title, required String body, required String action}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text('Cancel', style: Txt.sans(15, color: Tone.soft, weight: FontWeight.w500))),
          TextButton(onPressed: () => Navigator.pop(context, true), child: Text(action)),
        ],
      ),
    ) ??
    false;
