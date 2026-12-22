import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/foundation.dart' show setEquals;
import 'package:material_ui/material_ui.dart';

import 'entry_page.dart';
import 'feeling.dart';
import 'model.dart';
import 'store.dart';
import 'theme.dart';
import 'widgets.dart';

enum _Open { none, people, places, feelings }

/// Finding things again: search, filters for people, places, photos and
/// feelings, and a calendar with every day you wrote marked.
class BrowsePage extends StatefulWidget {
  const BrowsePage({super.key, this.panel = false, this.onLook, this.onOpen});

  /// In the valley: a panel under it, whose finds light up above.
  final bool panel;

  /// Told what's found; null when nothing is asked for.
  final ValueChanged<Set<String>?>? onLook;

  /// Opens an entry its own way, instead of on a page.
  final ValueChanged<Entry>? onOpen;

  @override
  State<BrowsePage> createState() => _BrowsePageState();
}

class _BrowsePageState extends State<BrowsePage> {
  final _q = TextEditingController();
  final _focus = FocusNode();
  String? _person, _place;
  Corner? _corner;
  String? _feeling;
  bool _photos = false;
  _Open _open = _Open.none;
  late DateTime _month;
  late DateTime _day;
  DiaryNav? _nav;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _month = DateTime(now.year, now.month);
    _day = DateTime(now.year, now.month, now.day);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_nav == null) {
      _nav = DiaryScope.nav(context)..addListener(_onNav);
      _onNav();
    }
  }

  void _onNav() {
    final nav = _nav!;
    if (nav.tab != 2) return;
    if (nav.browsePerson != null) {
      setState(() {
        _person = nav.browsePerson;
        _open = _Open.none;
      });
      nav.browsePerson = null;
    }
    if (nav.focusSearch) {
      nav.focusSearch = false;
      WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
    }
  }

  @override
  void dispose() {
    _nav?.removeListener(_onNav);
    _q.dispose();
    _focus.dispose();
    super.dispose();
  }

  bool get _filtering => _q.text.trim().isNotEmpty || _person != null || _place != null || _corner != null || _feeling != null || _photos;

  void _openEntry(Entry e) => widget.onOpen != null ? widget.onOpen!(e) : Navigator.push(context, EntryPage.route(e.id));

  Set<String>? _looked;

  /// Tells the valley what's found, once per change.
  void _look(Set<String>? ids) {
    if (widget.onLook == null || setEquals(ids, _looked)) return;
    _looked = ids;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onLook!(ids);
    });
  }

  void _toggle(_Open o) => setState(() => _open = _open == o ? _Open.none : o);

  @override
  Widget build(BuildContext context) {
    final store = DiaryScope.of(context);
    final person = _person == null ? null : store.person(_person!);
    if (!_filtering) _look(null);
    return SafeArea(
      top: !widget.panel,
      bottom: false,
      child: GestureDetector(
        onTap: () => FocusScope.of(context).unfocus(),
        behavior: HitTestBehavior.translucent,
        child: ListView(
          padding: EdgeInsets.fromLTRB(20, 20, 20, 24 + (widget.panel ? MediaQuery.viewPaddingOf(context).bottom : 0)),
          children: [
            if (!widget.panel) ...[Text('Browse', style: Txt.serif(30, height: 1.2)), const SizedBox(height: 16)],
            SearchField(
              controller: _q,
              focusNode: _focus,
              hint: 'Words, people, places…',
              height: 48,
              radius: 24,
              color: widget.panel ? Tone.raised : Tone.card,
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _FilterChip(
                  icon: FluentIcons.people_16_regular,
                  label: person?.called ?? 'People',
                  dot: person?.color,
                  active: person != null,
                  open: _open == _Open.people,
                  onTap: () => person != null ? setState(() => _person = null) : _toggle(_Open.people),
                ),
                _FilterChip(
                  icon: FluentIcons.location_16_regular,
                  label: _place ?? 'Places',
                  active: _place != null,
                  open: _open == _Open.places,
                  onTap: () => _place != null ? setState(() => _place = null) : _toggle(_Open.places),
                ),
                _FilterChip(
                  icon: FluentIcons.image_16_regular,
                  label: 'Photos',
                  active: _photos,
                  onTap: () => setState(() => _photos = !_photos),
                ),
                _FilterChip(
                  icon: FluentIcons.emoji_16_regular,
                  label: _corner?.label ?? _feeling ?? 'Feelings',
                  lead: _corner != null ? FeelingBadge(_corner!.x, _corner!.y, size: 14) : null,
                  dot: _feeling == null ? null : _wordColor(_feeling!),
                  active: _corner != null || _feeling != null,
                  open: _open == _Open.feelings,
                  onTap: () => _corner != null || _feeling != null
                      ? setState(() {
                          _corner = null;
                          _feeling = null;
                        })
                      : _toggle(_Open.feelings),
                ),
              ],
            ),
            if (_open != _Open.none) ...[const SizedBox(height: 12), _options(store)],
            const SizedBox(height: 16),
            if (_filtering) ..._results(store) else ..._calendar(store),
          ],
        ),
      ),
    );
  }

  /// A word's colour: where it sits on the field, or where you put it.
  Color _wordColor(String w) {
    final p = feelingWords[w];
    if (p != null) return feelingColor(p.$1, p.$2);
    final f = DiaryScope.read(context).entries.map((e) => e.feeling).firstWhere((f) => f != null && f.words.contains(w), orElse: () => null);
    return f?.color ?? Tone.sub;
  }

  Widget _options(DiaryStore store) {
    final List<Widget> items = switch (_open) {
      _Open.people => [
          for (final p in store.people)
            if (!p.isYou && store.entriesWith(p.id).isNotEmpty)
              PersonChip(p, onTap: () => setState(() {
                    _person = p.id;
                    _open = _Open.none;
                  })),
        ],
      _Open.places => [
          for (final p in store.places())
            Pill(
              onTap: () => setState(() {
                _place = p;
                _open = _Open.none;
              }),
              child: Text(p),
            ),
        ],
      _Open.feelings => [
          for (final c in Corner.values)
            if (store.entries.any((e) => e.feeling?.corner == c))
              Pill(
                onTap: () => setState(() {
                  _corner = c;
                  _open = _Open.none;
                }),
                padding: const EdgeInsets.only(left: 11, right: 14),
                child: Row(mainAxisSize: MainAxisSize.min, children: [FeelingBadge(c.x, c.y, size: 16), const SizedBox(width: 8), Text(c.label)]),
              ),
          for (final w in store.usedFeelingWords())
            Pill(
              onTap: () => setState(() {
                _feeling = w;
                _open = _Open.none;
              }),
              padding: const EdgeInsets.only(left: 12, right: 14),
              child: Row(mainAxisSize: MainAxisSize.min, children: [Dot(_wordColor(w), size: 10), const SizedBox(width: 8), Text(w)]),
            ),
        ],
      _Open.none => const [],
    };
    if (items.isEmpty) {
      return Text(
        switch (_open) {
          _Open.people => 'No one tagged yet. Add someone to an entry with “With”.',
          _Open.places => 'No places yet. Add one from the pin when you write.',
          _ => 'No feelings yet. Add one from the smiley when you write.',
        },
        style: Txt.sans(13, color: Tone.sub),
      );
    }
    return Wrap(spacing: 8, runSpacing: 8, children: items);
  }

  List<Widget> _results(DiaryStore store) {
    final found = store.search(query: _q.text, person: _person, place: _place, corner: _corner, feeling: _feeling, photos: _photos);
    _look({for (final e in found) e.id});
    return [
      Text(found.isEmpty ? 'Nothing found' : found.length == 1 ? '1 entry' : '${found.length} entries', style: Txt.caps(color: Tone.amber, size: 12.5)),
      const SizedBox(height: 6),
      if (_photos)
        LayoutBuilder(
          builder: (context, box) {
            final w = (box.maxWidth - 12) / 3;
            return Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final e in found)
                  for (final p in e.photos)
                    GestureDetector(onTap: () => _openEntry(e), child: DiaryPhoto(p, width: w, height: w, radius: 10, cacheWidth: 300)),
              ],
            );
          },
        )
      else
        for (final e in found) EntryTile(e, onTap: () => _openEntry(e)),
    ];
  }

  List<Widget> _calendar(DiaryStore store) {
    final now = DateTime.now();
    final written = store.daysWritten(_month.year, _month.month);
    final first = DateTime(_month.year, _month.month);
    final days = DateTime(_month.year, _month.month + 1, 0).day;
    final offset = first.weekday - 1;
    final onDay = store.onDay(_day.month, _day.day);
    final loose = store.inMonthOnly(_month.year, _month.month);
    final atNow = _month.year == now.year && _month.month == now.month;
    return [
      Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: Tone.bar, borderRadius: BorderRadius.circular(20), border: Border.all(color: Tone.rule)),
        child: Column(
          children: [
            Row(
              children: [
                RoundButton(
                  icon: FluentIcons.chevron_left_20_regular,
                  label: 'Previous month',
                  size: 36,
                  color: Tone.soft,
                  onTap: () => setState(() => _month = DateTime(_month.year, _month.month - 1)),
                ),
                Expanded(child: Center(child: Text('${monthName(_month.month)} ${_month.year}', style: Txt.sans(15, weight: FontWeight.w600)))),
                RoundButton(
                  icon: FluentIcons.chevron_right_20_regular,
                  label: 'Next month',
                  size: 36,
                  color: atNow ? Tone.dim : Tone.soft,
                  onTap: atNow ? null : () => setState(() => _month = DateTime(_month.year, _month.month + 1)),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                for (final d in const ['M', 'T', 'W', 'T', 'F', 'S', 'S'])
                  Expanded(child: Center(child: Text(d, style: Txt.sans(11, color: Tone.faint, weight: FontWeight.w600)))),
              ],
            ),
            const SizedBox(height: 6),
            LayoutBuilder(
              builder: (context, box) {
                final w = (box.maxWidth - 6 * 4) / 7;
                return Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: [
                    for (var i = 0; i < offset; i++) SizedBox(width: w, height: 40),
                    for (var d = 1; d <= days; d++)
                      () {
                        final date = DateTime(_month.year, _month.month, d);
                        final has = written.contains(d);
                        final sel = date == _day;
                        final future = date.isAfter(now);
                        return Semantics(
                          label: '$d ${monthName(_month.month)}${has ? ', written' : ''}',
                          selected: sel,
                          button: true,
                          excludeSemantics: true,
                          child: Material(
                            color: sel ? Tone.amber : (has ? Tone.raised : Colors.transparent),
                            borderRadius: BorderRadius.circular(12),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(12),
                              onTap: future ? null : () => setState(() => _day = date),
                              child: SizedBox(
                                width: w,
                                height: 40,
                                child: Stack(
                                  alignment: Alignment.center,
                                  children: [
                                    Text(
                                      '$d',
                                      style: Txt.sans(14,
                                          color: sel ? Tone.onAmber : future ? Tone.dim : has ? Tone.text : Tone.sub,
                                          weight: sel ? FontWeight.w600 : FontWeight.w400),
                                    ),
                                    if (has && !sel) const Positioned(bottom: 5, child: Dot(Tone.amber, size: 4)),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        );
                      }(),
                  ],
                );
              },
            ),
          ],
        ),
      ),
      const SizedBox(height: 16),
      Text('ON ${_day.day} ${monthName(_day.month).toUpperCase()}', style: Txt.caps(color: Tone.amber, size: 13)),
      const SizedBox(height: 6),
      if (onDay.isEmpty)
        Container(
          decoration: const BoxDecoration(border: Border(top: BorderSide(color: Tone.rule))),
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Text('Nothing written on this day, in any year.', style: Txt.sans(14, color: Tone.sub)),
        ),
      for (final e in onDay) EntryTile(e, lead: '${e.date.year}', onTap: () => _openEntry(e)),
      if (loose.isNotEmpty) ...[
        const SizedBox(height: 16),
        Text('SOMETIME IN ${monthName(_month.month).toUpperCase()} ${_month.year}', style: Txt.caps(size: 12.5)),
        const SizedBox(height: 6),
        for (final e in loose) EntryTile(e, onTap: () => _openEntry(e)),
      ],
    ];
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({required this.icon, required this.label, required this.onTap, this.active = false, this.open = false, this.dot, this.lead});

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;
  final bool open;
  final Color? dot;

  /// Shown instead of the dot or icon.
  final Widget? lead;

  @override
  Widget build(BuildContext context) => Pill(
        filled: open,
        selected: active,
        height: 36,
        onTap: onTap,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (lead != null) lead! else if (dot != null) Dot(dot!, size: 10) else Icon(icon, size: 16, color: active ? Tone.amber : Tone.soft),
            const SizedBox(width: 6),
            Text(label, style: Txt.sans(14, color: active ? Tone.amber : Tone.soft, weight: active ? FontWeight.w600 : FontWeight.w400)),
            if (active) ...[const SizedBox(width: 4), const Icon(FluentIcons.dismiss_12_regular, size: 12, color: Tone.amber)],
          ],
        ),
      );
}
