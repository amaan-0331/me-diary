import 'dart:async';
import 'dart:math' as math;

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../entry_page.dart';
import '../model.dart';
import '../person_page.dart';
import '../store.dart';
import '../theme.dart';
import '../when_sheet.dart';
import '../sky/wish.dart';
import '../widgets.dart';
import 'assistant_page.dart';
import 'edit_person_page.dart';
import 'engine.dart';
import 'layout.dart';
import 'people_page.dart';

/// Lines: everyone in your life as a line through the years. Partners
/// twine, children branch off their parents, memories glow as you pass
/// them. Tap to play your life back; drag to move; pinch to zoom.
class LinesPage extends StatefulWidget {
  const LinesPage({super.key});

  @override
  State<LinesPage> createState() => _LinesPageState();
}

class _LinesPageState extends State<LinesPage> {
  LinesController? _c;
  int _revision = -1;
  bool _touched = false;
  DiaryNav? _nav;
  Timer? _wish;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final store = DiaryScope.of(context);
    if (store.revision != _revision || _c == null) {
      _revision = store.revision;
      final data = buildLines(store);
      if (_c == null) {
        _c = LinesController(data: data);
      } else {
        _c!.data = data;
      }
    }
    if (_nav == null) {
      _nav = DiaryScope.nav(context)..addListener(_onNav);
      _onNav();
    }
  }

  void _onNav() {
    final nav = _nav!;
    final at = nav.linesAt;
    if (nav.tab == 1 && at != null) {
      nav.linesAt = null;
      _touched = true;
      _c?.goTo(at, duration: 1.1);
    }
    _maybeWish();
  }

  /// Now and then, for someone who writes most days, a meteor crosses the
  /// sky a little while after they open their life. At most once a day.
  void _maybeWish() {
    _wish?.cancel();
    if (_nav!.tab != 1 || !wishEarned(DiaryScope.read(context), DateTime.now())) return;
    _wish = Timer(Duration(seconds: 6 + math.Random().nextInt(14)), () {
      if (!mounted || _nav!.tab != 1 || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
      final store = DiaryScope.read(context), now = DateTime.now();
      if (wishEarned(store, now) && (_c?.sky.wish() ?? false)) wishSeen(store, now);
    });
  }

  @override
  void dispose() {
    _nav?.removeListener(_onNav);
    _wish?.cancel();
    _c?.dispose();
    super.dispose();
  }

  void _touch() {
    if (!_touched) setState(() => _touched = true);
  }

  Future<void> _setBirthday() async {
    final store = DiaryScope.read(context);
    final you = store.you;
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

  @override
  Widget build(BuildContext context) {
    final c = _c!;
    final store = DiaryScope.of(context);
    final alone = store.people.length == 1;
    final noBirthday = store.you.since == null;
    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 16, 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: ValueListenableBuilder<LinesStatus>(
                    valueListenable: c.status,
                    builder: (context, s, _) {
                      final born = c.data.youStart;
                      final age = (s.t - born).floor();
                      final present = s.t >= c.data.nowT - .02;
                      final who = noBirthday
                          ? null
                          : s.t < born
                              ? 'Before you were born'
                              : age == 0
                                  ? 'The year you were born'
                                  : present
                                      ? 'You’re $age'
                                      : 'You were $age';
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('YOUR LIFE', style: Txt.caps(size: 13)),
                          const SizedBox(height: 2),
                          Text('${s.t.floor()}', style: Txt.serif(40, height: 1.1)),
                          Text(
                            [?who, s.count == 1 ? '1 person' : '${s.count} people'].join(' · '),
                            style: Txt.sans(13, color: Tone.sub),
                          ),
                        ],
                      );
                    },
                  ),
                ),
                ValueListenableBuilder<LinesStatus>(
                  valueListenable: c.status,
                  builder: (context, s, _) => (s.zoom - 1).abs() > .05
                      ? Padding(
                          padding: const EdgeInsets.only(right: 8, bottom: 4),
                          child: Pill(
                            filled: false,
                            height: 36,
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            onTap: () => c.setZoom(1),
                            child: Semantics(
                              label: 'Back to the usual zoom',
                              child: Text('${s.zoom.toStringAsFixed(1)}×', style: Txt.sans(13, color: Tone.soft, weight: FontWeight.w600)),
                            ),
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: RoundButton(
                    icon: FluentIcons.people_24_regular,
                    label: 'People',
                    filled: true,
                    onTap: () => Navigator.push(context, PeoplePage.route()),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: Container(
              decoration: const BoxDecoration(border: Border(top: BorderSide(color: Color(0xFF1E2029)))),
              child: Stack(
                children: [
                  Positioned.fill(
                    child: Semantics(
                      label: 'Timeline of the people in your life. Tap a line to see who it is, drag up and down through the years or sideways to look around, pinch to zoom.',
                      child: LinesView(controller: c, onInteract: _touch),
                    ),
                  ),
                  Positioned(
                    top: 10,
                    right: 12,
                    child: ValueListenableBuilder<bool>(
                      valueListenable: c.offCenter,
                      builder: (context, off, _) => AnimatedOpacity(
                        opacity: off ? 1 : 0,
                        duration: const Duration(milliseconds: 180),
                        child: IgnorePointer(
                          ignoring: !off,
                          child: Pill(
                            height: 32,
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            onTap: () => c.recenter(),
                            child: Row(mainAxisSize: MainAxisSize.min, children: [
                              const Icon(FluentIcons.target_16_regular, size: 16, color: Tone.amber),
                              const SizedBox(width: 6),
                              Text('Back to you', style: Txt.sans(13, weight: FontWeight.w600)),
                            ]),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (alone || noBirthday)
                    Positioned(
                      left: 58,
                      right: 14,
                      bottom: 14,
                      child: _StartCard(
                        alone: alone,
                        noBirthday: noBirthday,
                        onBirthday: _setBirthday,
                        onAssistant: () => Navigator.push(context, AssistantPage.route()),
                        onAdd: () {
                          final p = store.addPerson('', group: PersonGroup.family);
                          Navigator.push(context, EditPersonPage.route(p.id, isNew: true));
                        },
                      ),
                    )
                  else
                    Positioned(
                      left: 58,
                      right: 14,
                      bottom: 14,
                      child: ValueListenableBuilder<String?>(
                        valueListenable: c.selected,
                        builder: (context, id, _) => id != null && c.data.byId[id] != null
                            ? _Selected(
                                key: ValueKey(id),
                                line: c.data.byId[id]!,
                                person: store.person(id),
                                about: store.person(id) == null ? '' : store.describe(store.person(id)!),
                                memories: c.data.memories.where((m) => m.who == id).length,
                                onClose: () => c.select(null),
                                onOpen: () => Navigator.push(context, PersonPage.route(id)),
                                onDate: () => Navigator.push(context, EditPersonPage.route(id)),
                              )
                            : _CaptionSwitch(caption: c.caption, people: () => c.data.byId, showHint: !_touched),
                      ),
                    ),
                ],
              ),
            ),
          ),
          Container(
            decoration: const BoxDecoration(border: Border(top: BorderSide(color: Tone.rule))),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                _Control(icon: FluentIcons.previous_20_regular, label: 'Start', semantic: 'Jump to the beginning', onTap: () => _act(c.toStart)),
                _Control(icon: FluentIcons.chevron_up_20_regular, label: 'Memory', semantic: 'Previous memory', onTap: () => _act(c.previousMemory)),
                Expanded(
                  child: Center(
                    child: ValueListenableBuilder<bool>(
                      valueListenable: c.playingNow,
                      builder: (context, playing, _) => Semantics(
                        button: true,
                        label: playing ? 'Pause' : 'Play',
                        child: Material(
                          color: Tone.amber,
                          shape: const CircleBorder(),
                          child: InkWell(
                            customBorder: const CircleBorder(),
                            onTap: () => _act(c.toggle),
                            child: SizedBox(
                              width: 56,
                              height: 56,
                              child: Icon(playing ? FluentIcons.pause_24_filled : FluentIcons.play_24_filled, color: Tone.onAmber),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                _Control(icon: FluentIcons.chevron_down_20_regular, label: 'Memory', semantic: 'Next memory', onTap: () => _act(c.nextMemory)),
                _Control(icon: FluentIcons.next_20_regular, label: 'Today', semantic: 'Jump to today', onTap: () => _act(c.toNow)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _act(VoidCallback f) {
    f();
    _touch();
  }
}

class _Control extends StatelessWidget {
  const _Control({required this.icon, required this.label, required this.semantic, required this.onTap});

  final IconData icon;
  final String label;
  final String semantic;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Expanded(
        child: Semantics(
          button: true,
          label: semantic,
          excludeSemantics: true,
          child: InkResponse(
            onTap: onTap,
            radius: 32,
            child: SizedBox(
              height: 56,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 22, color: Tone.soft),
                  const SizedBox(height: 3),
                  Text(label, style: Txt.sans(11, color: Tone.sub)),
                ],
              ),
            ),
          ),
        ),
      );
}

/// The memory the timeline is passing, or the hint before you've touched
/// anything. Each change gets its own key, so quick changes (a jump past
/// several memories) cross-fade cleanly.
class _CaptionSwitch extends StatefulWidget {
  const _CaptionSwitch({required this.caption, required this.people, required this.showHint});

  final ValueListenable<LineMemory?> caption;
  final Map<String, LinePerson> Function() people;
  final bool showHint;

  @override
  State<_CaptionSwitch> createState() => _CaptionSwitchState();
}

class _CaptionSwitchState extends State<_CaptionSwitch> {
  int _n = 0;

  @override
  void initState() {
    super.initState();
    widget.caption.addListener(_changed);
  }

  @override
  void didUpdateWidget(_CaptionSwitch old) {
    super.didUpdateWidget(old);
    if (old.caption != widget.caption) {
      old.caption.removeListener(_changed);
      widget.caption.addListener(_changed);
    }
    if (old.showHint != widget.showHint) _n++;
  }

  void _changed() => setState(() => _n++);

  @override
  void dispose() {
    widget.caption.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cap = widget.caption.value;
    final Widget child = cap != null
        ? _Caption(memory: cap, person: widget.people()[cap.who])
        : widget.showHint
            ? Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: Text('Tap a line to see who · drag through the years · pinch to zoom', textAlign: TextAlign.center, style: Txt.sans(12, color: Tone.faint)),
              )
            : const SizedBox.shrink();
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 250),
      layoutBuilder: (current, previous) => Stack(alignment: Alignment.bottomCenter, children: [...previous, ?current]),
      child: KeyedSubtree(key: ValueKey(_n), child: child),
    );
  }
}

class _Caption extends StatelessWidget {
  const _Caption({required this.memory, required this.person});

  final LineMemory memory;
  final LinePerson? person;

  @override
  Widget build(BuildContext context) {
    final color = person?.color ?? Tone.amber;
    return DecoratedBox(
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), boxShadow: Lift.card),
      child: Material(
        color: Tone.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: const BorderSide(color: Tone.edge)),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => Navigator.push(context, EntryPage.route(memory.entryId)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Dot(color),
                    const SizedBox(width: 8),
                    Text(person?.name ?? '', style: Txt.sans(12, color: color, weight: FontWeight.w600)),
                    Text(' · ${memory.when}', style: Txt.sans(12, color: Tone.sub)),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  memory.text.isEmpty ? 'A photo' : memory.text,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: Txt.serif(15),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The line you tapped: who they are to you, their years, and the way to
/// their page.
class _Selected extends StatelessWidget {
  const _Selected({
    super.key,
    required this.line,
    required this.person,
    required this.about,
    required this.memories,
    required this.onClose,
    required this.onOpen,
    required this.onDate,
  });

  final LinePerson line;
  final Person? person;
  final String about;
  final int memories;
  final VoidCallback onClose;
  final VoidCallback onOpen;
  final VoidCallback onDate;

  @override
  Widget build(BuildContext context) {
    final years = line.end != null
        ? '${line.start.floor()}–${line.end!.floor()}'
        : line.dated
            ? '${person?.sinceWord == 'Met' ? 'Since' : 'Born'} ${line.start.floor()}'
            : null;
    final facts = [
      if (about.isNotEmpty) about,
      ?years,
      memories == 0 ? 'No memories yet' : memories == 1 ? '1 memory' : '$memories memories',
    ].join(' · ');
    return DecoratedBox(
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), boxShadow: Lift.card),
      child: Material(
        color: Tone.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: const BorderSide(color: Tone.edge)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 6, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Dot(line.color, size: 10, glow: true),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      line.isYou ? 'You' : (line.name.isEmpty ? 'Someone' : line.name),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Txt.serif(18, color: Tone.text),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: onClose,
                    icon: const Icon(FluentIcons.dismiss_16_regular, size: 16, color: Tone.faint),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Text(facts, style: Txt.sans(13, color: Tone.sub, height: 1.4)),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  Pill(
                    selected: true,
                    height: 34,
                    onTap: onOpen,
                    child: Text(line.isYou ? 'Your page' : 'Open', style: Txt.sans(13, weight: FontWeight.w600)),
                  ),
                  if (!line.dated && !line.isYou)
                    Pill(
                      height: 34,
                      onTap: onDate,
                      child: Text(person?.sinceWord == 'Born' ? 'When were they born?' : 'When did you meet?', style: Txt.sans(13)),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Shown while Lines is still empty: set your birthday, add your people.
class _StartCard extends StatelessWidget {
  const _StartCard({required this.alone, required this.noBirthday, required this.onBirthday, required this.onAdd, required this.onAssistant});

  final bool alone;
  final bool noBirthday;
  final VoidCallback onBirthday;
  final VoidCallback onAdd;
  final VoidCallback onAssistant;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        decoration: BoxDecoration(
          color: const Color(0xF01C1E27),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Tone.edge),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              alone ? 'Your life, as lines' : 'Where does your line start?',
              style: Txt.serif(18, height: 1.3),
            ),
            const SizedBox(height: 6),
            Text(
              alone
                  ? 'Add the people in your life. Partners twine together, children branch off their parents, and every memory you tag lights up on their line.'
                  : 'Add your birthday so Me can say how old you were.',
              style: Txt.sans(13, color: Tone.sub, height: 1.45),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (noBirthday)
                  Pill(
                    filled: !alone,
                    selected: !alone,
                    onTap: onBirthday,
                    child: const Text('Your birthday'),
                  ),
                if (alone)
                  Pill(
                    selected: true,
                    onTap: onAdd,
                    child: const Row(mainAxisSize: MainAxisSize.min, children: [Icon(FluentIcons.add_16_regular), SizedBox(width: 6), Text('Add someone')]),
                  ),
                if (alone)
                  Pill(
                    onTap: onAssistant,
                    child: const Row(mainAxisSize: MainAxisSize.min, children: [Icon(FluentIcons.sparkle_16_regular), SizedBox(width: 6), Text('Ask an assistant')]),
                  ),
              ],
            ),
          ],
        ),
      );
}

/// A small, still-moving copy of the lines above an editing sheet, so you
/// see what a change does as you make it. [at] moves it to a moment.
class LinesPreview extends StatefulWidget {
  const LinesPreview({super.key, required this.data, this.focus, this.at, this.height = 200, this.live = true});

  final LinesData data;

  /// Whether to say it's a live preview (not for your lines as they are).
  final bool live;
  final Set<String>? focus;
  final double? at;
  final double height;

  @override
  State<LinesPreview> createState() => _LinesPreviewState();
}

class _LinesPreviewState extends State<LinesPreview> {
  late final LinesController _c = LinesController(
    data: widget.data,
    zoom: .5,
    nowRatio: .3,
    quiet: true,
    focus: widget.focus,
    at: widget.at ?? widget.data.nowT,
  )..centerOn(widget.focus, animate: false);

  @override
  void didUpdateWidget(LinesPreview old) {
    super.didUpdateWidget(old);
    if (old.data != widget.data) _c.data = widget.data;
    _c.focus = widget.focus;
    if (!_same(old.focus, widget.focus)) _c.centerOn(widget.focus);
    if (old.at != widget.at) _c.goTo(widget.at ?? widget.data.nowT, duration: .9);
  }

  static bool _same(Set<String>? a, Set<String>? b) => (a ?? const {}).length == (b ?? const {}).length && (a ?? const {}).containsAll(b ?? const {});

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
        height: widget.height,
        child: Stack(
          children: [
            Positioned.fill(child: ExcludeSemantics(child: LinesView(controller: _c, interactive: false))),
            if (widget.live)
              Positioned(
                top: 12,
                right: 12,
                child: Container(
                  height: 26,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  color: const Color(0xD9121319),
                  borderRadius: BorderRadius.circular(13),
                  border: Border.all(color: Tone.edge),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Dot(Tone.amber, size: 6),
                    const SizedBox(width: 6),
                    Text('Live preview', style: Txt.sans(11, color: Tone.sub, weight: FontWeight.w600)),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
}

/// The page shape the editing sheets share: the live preview on top and a
/// sheet over the rest, its top edge rounded and tucked over the preview.
class SheetScaffold extends StatelessWidget {
  const SheetScaffold({super.key, required this.previewHeight, required this.preview, required this.child});

  final double previewHeight;
  final Widget preview;
  final Widget child;

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          bottom: false,
          child: Stack(
            children: [
              Positioned(left: 0, right: 0, top: 0, height: previewHeight, child: preview),
              Positioned(
                left: 0,
                right: 0,
                top: previewHeight - 24,
                bottom: 0,
                child: Container(
                  clipBehavior: Clip.antiAlias,
                  decoration: const BoxDecoration(
                    color: Tone.card,
                    borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
                    boxShadow: Lift.sheet,
                  ),
                  child: Column(children: [const SheetHandle(), Expanded(child: child)]),
                ),
              ),
            ],
          ),
        ),
      );
}
