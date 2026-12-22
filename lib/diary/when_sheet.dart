import 'dart:math' as math;

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:material_ui/material_ui.dart';

import 'model.dart';
import 'store.dart';
import 'theme.dart';
import 'widgets.dart';

/// What the date sheet gave back: a date, or none ("not sure").
class WhenPick {
  const WhenPick(this.date);

  final FuzzyDate? date;
}

/// "When did this happen?": a day, a month, a year (early, mid or late if
/// you like) or only around a year. Close enough is fine.
///
/// [secondary] is the left-hand button ("Back to today", "Not sure"); it
/// returns [secondaryValue]. Null when dismissed.
Future<WhenPick?> pickWhen(
  BuildContext context, {
  FuzzyDate? initial,
  String title = 'When did this happen?',
  String subtitle = 'Close enough is fine. You can sharpen it later.',
  String secondary = 'Back to today',
  FuzzyDate? secondaryValue,
  String done = 'Set date',
  int minYear = 1900,
  Widget? top,
}) =>
    showModalBottomSheet<WhenPick>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => _WhenSheet(
        initial: initial,
        title: title,
        subtitle: subtitle,
        secondary: secondary,
        secondaryValue: secondaryValue,
        done: done,
        minYear: minYear,
        top: top,
      ),
    );

/// Asks when you were born, and keeps it: where your line starts.
Future<void> askBirthday(BuildContext context) async {
  final store = DiaryScope.read(context), you = store.you;
  final pick = await pickWhen(
    context,
    initial: you.since ?? FuzzyDate.year(DateTime.now().year - 25),
    title: 'When were you born?',
    subtitle: 'Your line starts here. A year is enough.',
    secondary: 'Cancel',
    secondaryValue: you.since,
    done: 'Set',
  );
  if (pick == null) return;
  you.since = pick.date;
  store.putPerson(you);
}

class _WhenSheet extends StatefulWidget {
  const _WhenSheet({
    required this.initial,
    required this.title,
    required this.subtitle,
    required this.secondary,
    required this.secondaryValue,
    required this.done,
    required this.minYear,
    this.top,
  });

  final FuzzyDate? initial;
  final String title;
  final String subtitle;
  final String secondary;
  final FuzzyDate? secondaryValue;
  final String done;
  final int minYear;
  final Widget? top;

  @override
  State<_WhenSheet> createState() => _WhenSheetState();
}

class _WhenSheetState extends State<_WhenSheet> {
  static const _short = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  final _now = DateTime.now();
  late DatePrecision _mode;
  late int _year;
  int _month = 1;
  int _day = 1;
  YearPart? _part;
  ScrollController? _years;

  @override
  void initState() {
    super.initState();
    final i = widget.initial;
    _mode = i?.precision ?? DatePrecision.year;
    _year = i?.year ?? _now.year;
    _month = i?.month ?? (_year == _now.year ? _now.month : 6);
    _day = i?.day ?? (_year == _now.year && _month == _now.month ? _now.day : 1);
    _part = i?.part;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Start with the chosen year in the middle of the row.
    _years ??= ScrollController(initialScrollOffset: math.max(0, (_year - widget.minYear - 2) * _yearExtent));
  }

  @override
  void dispose() {
    _years?.dispose();
    super.dispose();
  }

  double get _yearExtent => (MediaQuery.sizeOf(context).width - 40 + 6) / 5;

  int get _daysIn => DateTime(_year, _month + 1, 0).day;

  FuzzyDate get _value => switch (_mode) {
        DatePrecision.day => FuzzyDate.day(_year, _month, math.min(_day, _daysIn)),
        DatePrecision.month => FuzzyDate.month(_year, _month),
        DatePrecision.year => FuzzyDate.year(_year, _part),
        DatePrecision.around => FuzzyDate.around(_year),
      };

  bool _future(int y, [int? m, int? d]) {
    if (y != _now.year) return y > _now.year;
    if (m == null) return false;
    if (m != _now.month) return m > _now.month;
    return d != null && d > _now.day;
  }

  void _setYear(int y) => setState(() {
        _year = y;
        if (_future(_year, _month)) _month = _now.month;
        if (_future(_year, _month, _day)) _day = _now.day;
      });

  Widget _label(String s, [String? extra]) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Text.rich(TextSpan(children: [
          TextSpan(text: s),
          if (extra != null) TextSpan(text: ' · $extra', style: Txt.sans(13, color: Tone.faint)),
        ]), style: Txt.sans(13, color: Tone.sub, weight: FontWeight.w600)),
      );

  Widget _cell(String text, {required bool on, required VoidCallback? onTap, bool outlined = false, double height = 44}) {
    final off = onTap == null;
    return Semantics(
      selected: on,
      button: true,
      child: Material(
        color: on ? (outlined ? Tone.amberWash : Tone.amber) : (outlined ? Colors.transparent : Tone.raised),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: outlined ? BorderSide(color: on ? Tone.amber : Tone.edge) : BorderSide.none,
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: SizedBox(
            height: height,
            child: Center(
              child: Text(
                text,
                style: Txt.sans(
                  outlined ? 14 : 15,
                  color: on ? (outlined ? Tone.amber : Tone.onAmber) : off ? Tone.dim : (outlined ? Tone.soft : Tone.sub),
                  weight: on ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _grid(int count, int columns, Widget Function(int i) cell, {double gap = 6}) => LayoutBuilder(
        builder: (context, box) {
          final w = (box.maxWidth - gap * (columns - 1)) / columns;
          return Wrap(spacing: gap, runSpacing: gap, children: [for (var i = 0; i < count; i++) SizedBox(width: w, child: cell(i))]);
        },
      );

  @override
  Widget build(BuildContext context) {
    final years = _now.year - widget.minYear + 1;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewPaddingOf(context).bottom),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SheetHandle(),
          const SizedBox(height: 16),
          Text(widget.title, style: Txt.serif(24, height: 1.25)),
          const SizedBox(height: 4),
          Text(widget.subtitle, style: Txt.sans(14, color: Tone.sub, height: 1.5)),
          if (widget.top != null) ...[const SizedBox(height: 18), widget.top!],
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(color: Tone.page, borderRadius: BorderRadius.circular(14)),
            child: Row(
              children: [
                for (final (m, label) in const [
                  (DatePrecision.day, 'Day'),
                  (DatePrecision.month, 'Month'),
                  (DatePrecision.year, 'Year'),
                  (DatePrecision.around, 'Around'),
                ])
                  Expanded(
                    child: Semantics(
                      selected: _mode == m,
                      button: true,
                      child: GestureDetector(
                        onTap: () => setState(() => _mode = m),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          height: 40,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(color: _mode == m ? Tone.edge : Colors.transparent, borderRadius: BorderRadius.circular(10)),
                          child: Text(label,
                              style: Txt.sans(14, color: _mode == m ? Tone.text : Tone.sub, weight: _mode == m ? FontWeight.w600 : FontWeight.w500)),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          _label('Year'),
          SizedBox(
            height: 44,
            child: ListView.builder(
              controller: _years,
              scrollDirection: Axis.horizontal,
              itemExtent: _yearExtent,
              itemCount: years,
              itemBuilder: (context, i) {
                final y = widget.minYear + i;
                return Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: _cell('$y', on: y == _year, onTap: () => _setYear(y)),
                );
              },
            ),
          ),
          if (_mode == DatePrecision.month || _mode == DatePrecision.day) ...[
            const SizedBox(height: 18),
            _label('Month'),
            _grid(12, 6, (i) => _cell(_short[i], on: _month == i + 1, height: 40, onTap: _future(_year, i + 1) ? null : () => setState(() => _month = i + 1))),
          ],
          if (_mode == DatePrecision.day) ...[
            const SizedBox(height: 18),
            _label('Day'),
            _grid(_daysIn, 7, (i) => _cell('${i + 1}', on: math.min(_day, _daysIn) == i + 1, height: 38, onTap: _future(_year, _month, i + 1) ? null : () => setState(() => _day = i + 1))),
          ],
          if (_mode == DatePrecision.year) ...[
            const SizedBox(height: 18),
            _label('Part of the year', 'optional'),
            _grid(3, 3, (i) {
              final p = YearPart.values[i];
              return _cell(const ['Early', 'Middle', 'Late'][i], outlined: true, on: _part == p, onTap: () => setState(() => _part = _part == p ? null : p));
            }, gap: 6),
          ],
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(color: Tone.page, borderRadius: BorderRadius.circular(14)),
            child: Row(
              children: [
                const Icon(FluentIcons.calendar_ltr_20_regular, size: 18, color: Tone.sub),
                const SizedBox(width: 10),
                Expanded(
                  child: Text.rich(
                    TextSpan(children: [
                      const TextSpan(text: 'Shows as '),
                      TextSpan(text: _value.label, style: Txt.sans(14, weight: FontWeight.w600)),
                      const TextSpan(text: ' in your diary'),
                    ]),
                    style: Txt.sans(14, color: Tone.sub),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(child: BigButton(label: widget.secondary, primary: false, onTap: () => Navigator.pop(context, WhenPick(widget.secondaryValue)))),
              const SizedBox(width: 10),
              Expanded(child: BigButton(label: widget.done, onTap: () => Navigator.pop(context, WhenPick(_value)))),
            ],
          ),
        ],
      ),
    );
  }
}
