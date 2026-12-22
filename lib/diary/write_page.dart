import 'dart:async';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../telemetry/telemetry.dart';
import 'entry_page.dart';
import 'feeling.dart';
import 'here.dart';
import 'model.dart';
import 'person_page.dart';
import 'sheets.dart';
import 'store.dart';
import 'suggestion_row.dart';
import 'theme.dart';
import 'valley/land.dart' show fieldColor;
import 'valley/on.dart';
import 'when_sheet.dart';
import 'widgets.dart';

/// What to open straight away on a new entry.
enum WriteStart { text, photo, someone, memory }

/// What the valley shows of an entry while you write it.
class Plot extends ChangeNotifier {
  /// What the new entry will be called: where it grows follows from it.
  final id = DiaryStore.newId();

  Color? color;
  Big? big;

  /// The entry, once there's something to keep.
  String? entryId;

  void show(Entry e) {
    final c = e.feeling == null ? null : fieldColor(e.feeling);
    entryId = e.isEmpty ? null : e.id;
    if (c == color && e.big == big) return;
    color = c;
    big = e.big;
    notifyListeners();
  }
}

/// Writing: the words first, everything else a tap away. Saves as you go;
/// nothing is lost if you leave.
class WritePage extends StatefulWidget {
  const WritePage({super.key, this.entryId, this.start = WriteStart.text, this.withPerson, this.date, this.plot});

  /// The entry to change; null for a new one.
  final String? entryId;
  final WriteStart start;
  final String? withPerson;

  /// When a new entry happened, if not now.
  final FuzzyDate? date;

  /// In the valley: the plot it will be planted in, in view above the words.
  final Plot? plot;

  static Route<void> route({String? entryId, WriteStart start = WriteStart.text, String? withPerson, FuzzyDate? date, Plot? plot}) =>
      diaryRoute((_) => WritePage(entryId: entryId, start: start, withPerson: withPerson, date: date, plot: plot), name: '/diary/write', sheet: true, over: plot != null);

  @override
  State<WritePage> createState() => _WritePageState();
}

enum _Saved { nothing, saving, saved }

class _WritePageState extends State<WritePage> {
  late final DiaryStore _store;
  late Entry _e;
  late final bool _isNew;
  late final TextEditingController _text;
  final _focus = FocusNode();
  Timer? _debounce, _suggestSoon, _feelSoon;
  _Saved _saved = _Saved.nothing;
  bool _inStore = false;
  bool _closed = false;

  @override
  void initState() {
    super.initState();
    _store = DiaryScope.read(context);
    final existing = widget.entryId == null ? null : _store.entry(widget.entryId!);
    _isNew = existing == null;
    final now = DateTime.now();
    _e =
        existing?.copy() ??
        Entry(
          id: widget.plot?.id ?? DiaryStore.newId(),
          date: widget.date ?? FuzzyDate.of(now),
          minute: widget.date == null ? now.hour * 60 + now.minute : null,
          written: now,
          people: [?widget.withPerson],
        );
    _inStore = !_isNew;
    _hints.dateSet = !_isNew || widget.start == WriteStart.memory || widget.date != null;
    _text = TextEditingController(text: _e.text)..addListener(_onText);
    // A new entry about now gets the weather and place. Only a plain new
    // entry asks for the permission; the others open a picker straight away.
    if (_isNew && widget.start != WriteStart.memory && widget.date == null) _fillHere(ask: widget.start == WriteStart.text);
    WidgetsBinding.instance.addPostFrameCallback((_) => _startWith(widget.start));
  }

  Future<void> _startWith(WriteStart s) async {
    switch (s) {
      case WriteStart.text:
        if (_isNew) _focus.requestFocus();
      case WriteStart.photo:
        await _addPhotos();
      case WriteStart.someone:
        await _pickPeople();
      case WriteStart.memory:
        _e
          ..date = FuzzyDate.year(DateTime.now().year - 5)
          ..minute = null
          ..weather = null;
        setState(() {});
        await _pickDate();
        if (mounted) _focus.requestFocus();
    }
  }

  /// The weather and place where you are, unless you've set or removed them
  /// meanwhile, or moved the entry to another day.
  Future<void> _fillHere({required bool ask}) async {
    final here = await Here.now(ask: ask);
    if (!mounted || _closed || !_isToday) return;
    final weather = _weatherTouched ? null : here.weather, place = _placeTouched ? null : here.place;
    if (weather == null && place == null) return;
    setState(() {
      if (weather != null) _e.weather = weather;
      if (place != null) _e.place = _autoPlace = place;
    });
    if (_inStore || !_e.isEmpty) _changed();
  }

  bool _weatherTouched = false, _placeTouched = false;

  /// The place filled in from where you are, while it's still that.
  String? _autoPlace;

  bool get _isToday => _e.date.sameDay(DateTime.now());

  void _onText() {
    if (_e.text == _text.text) return;
    if (_text.text.length > _e.text.length) Telemetry.typed();
    _e.text = _text.text;
    _changed();
    _suggestSoon?.cancel();
    _suggestSoon = Timer(const Duration(milliseconds: 300), _suggest);
    _feelSoon?.cancel();
    _feelSoon = Timer(const Duration(milliseconds: 800), _feel);
  }

  // Suggestions -----------------------------------------------------------

  final _hints = Suggestions();

  void _suggest() {
    if (!mounted || _closed) return;
    setState(() => _hints.read(_store, _e.text));
  }

  Future<void> _feel() async {
    if (await _hints.feel(_e.text, _e) && mounted && !_closed) setState(() {});
  }

  void _setFeeling(Feeling? f) {
    _hints.feelingChanged(_e.feeling, f);
    setState(() => _e.feeling = f);
    _changed();
  }

  void _changed() {
    widget.plot?.show(_e);
    setState(() => _saved = _Saved.saving);
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 700), _save);
  }

  void _save() {
    _debounce?.cancel();
    if (_e.isEmpty) {
      if (_inStore && _isNew) {
        _store.deleteEntry(_e.id);
        _inStore = false;
      }
      if (mounted) setState(() => _saved = _Saved.nothing);
      return;
    }
    _store.putEntry(_e.copy());
    _inStore = true;
    if (mounted) setState(() => _saved = _Saved.saved);
  }

  /// Leaving: keep it if there's anything in it; a new empty one goes.
  void _commit() {
    if (_closed) return;
    _closed = true;
    _debounce?.cancel();
    widget.plot?.show(_e);
    if (_e.isEmpty) {
      if (_isNew) {
        if (_inStore) _store.deleteEntry(_e.id);
        _store.dropPhotos(_e.photos);
      } else {
        // Emptied an existing entry: keep what it had rather than lose it silently.
        return;
      }
    } else {
      _store.putEntry(_e.copy());
    }
    _store.flush();
  }

  void _done() {
    _commit();
    final nav = Navigator.of(context);
    // In the valley you see it planted instead.
    if (_isNew && !_e.isEmpty && widget.plot == null) {
      nav.pushReplacement(EntryPage.route(_e.id));
    } else {
      nav.pop();
    }
  }

  @override
  void dispose() {
    if (!_closed) scheduleMicrotask(_commit);
    _debounce?.cancel();
    _suggestSoon?.cancel();
    _feelSoon?.cancel();
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  // Things to add -------------------------------------------------------

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final pick = await pickWhen(context, initial: _e.date, secondaryValue: FuzzyDate.of(now));
    final d = pick?.date;
    if (d == null || !mounted) return;
    _hints.dateSet = true;
    _setDate(d);
  }

  void _setDate(FuzzyDate d) {
    final now = DateTime.now();
    setState(() {
      final wasToday = _isToday;
      _e.date = d;
      if (d.sameDay(now)) {
        if (!wasToday || _e.minute == null) _e.minute = now.hour * 60 + now.minute;
      } else {
        _e.weather = null;
        // Where you are now isn't where it happened.
        if (_autoPlace != null && _e.place == _autoPlace) _e.place = null;
        // The time it was written doesn't belong to another day.
        if (d.day == null || wasToday) _e.minute = null;
      }
    });
    _changed();
  }

  Future<void> _addPhotos() async {
    final names = await addPhotos(context);
    if (names.isEmpty || !mounted) return;
    setState(() => _e.photos.addAll(names));
    _changed();
  }

  Future<void> _pickPeople() async {
    final ids = await pickPeople(context, _e.people);
    if (ids == null || !mounted) return;
    setState(() => _e.people = ids);
    _changed();
  }

  Future<void> _pickFeeling() async {
    final m = await pickFeeling(context, _e.feeling);
    if (m == null || !mounted) return;
    _setFeeling(m.$1);
  }

  Future<void> _pickBig() async {
    final b = await pickBig(context, _e.big);
    if (b == null || !mounted) return;
    setState(() => _e.big = b.$1);
    _changed();
  }

  Future<void> _pickPlace() async {
    final p = await pickPlace(context, _e.place);
    if (p == null || !mounted) return;
    _placeTouched = true;
    setState(() => _e.place = p.$1);
    _changed();
  }

  void _photoMenu(String name) => showModalBottomSheet<void>(
    context: context,
    builder: (context) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SheetHandle(),
          Padding(
            padding: const EdgeInsets.all(16),
            child: DiaryPhoto(name, height: 220, width: double.infinity, cacheWidth: 900),
          ),
          ListTile(
            leading: const Icon(FluentIcons.delete_24_regular, color: Color(0xFFF2766B)),
            title: Text('Remove photo', style: Txt.sans(15, color: const Color(0xFFF2766B))),
            onTap: () {
              Navigator.pop(context);
              setState(() => _e.photos.remove(name));
              _store.dropPhotos([name]);
              _changed();
            },
          ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );

  // Building ---------------------------------------------------------------

  String get _dateLabel {
    final d = _e.date;
    if (d.day == null) return d.label;
    final day = relativeDay(d);
    final m = _e.minute;
    return m == null ? day : '$day, ${clock(context, m)}';
  }

  @override
  Widget build(BuildContext context) {
    final people = _e.people.map(_store.person).whereType<Person>().toList();
    final memory = !_isToday, plot = widget.plot != null;
    final savedNote = AnimatedSwitcher(
                          duration: const Duration(milliseconds: 200),
                          child: switch (_saved) {
                            _Saved.nothing => const SizedBox.shrink(),
                            _Saved.saving => Padding(
                              key: const ValueKey('saving'),
                              padding: const EdgeInsets.only(right: 8),
                              child: Text('Saving…', style: Txt.sans(13, color: plot ? Tone.text : Tone.faint)),
                            ),
                            _Saved.saved => Padding(
                              key: const ValueKey('saved'),
                              padding: const EdgeInsets.only(right: 8),
                              child: Row(
                                children: [
                                  Icon(FluentIcons.checkmark_16_regular, size: 16, color: plot ? Tone.text : Tone.faint),
                                  const SizedBox(width: 6),
                                  Text('Saved', style: Txt.sans(13, color: plot ? Tone.text : Tone.faint)),
                                ],
                              ),
                            ),
                          },
                        );
    final header = Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
                child: Row(
                  children: [
                    RoundButton(icon: FluentIcons.dismiss_24_regular, label: 'Close', filled: plot, onTap: () => Navigator.maybePop(context)),
                    const Spacer(),
                    Pill(
                      onTap: _pickDate,
                      height: 40,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(_dateLabel, style: Txt.sans(14, weight: FontWeight.w500)),
                          const SizedBox(width: 6),
                          const Icon(FluentIcons.chevron_down_16_regular, size: 16, color: Tone.sub),
                        ],
                      ),
                    ),
                    const Spacer(),
                    if (plot)
                      DecoratedBox(
                        decoration: BoxDecoration(color: _saved == _Saved.nothing ? Colors.transparent : Tone.card, borderRadius: BorderRadius.circular(20)),
                        child: Padding(padding: const EdgeInsets.fromLTRB(14, 11, 6, 11), child: savedNote),
                      )
                    else
                      TextButton(onPressed: _done, child: const Text('Done')),
                  ],
                ),
              );
    final rest = <Widget>[
              if (_e.weather != null || _e.place != null || _e.feeling != null || _e.big != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        if (_e.weather != null)
                          InfoChip(
                            icon: FluentIcons.weather_partly_cloudy_day_20_regular,
                            label: _e.weather!.label(),
                            onRemove: () {
                              _weatherTouched = true;
                              setState(() => _e.weather = null);
                              _changed();
                            },
                          ),
                        if (_e.place != null)
                          InfoChip(
                            icon: FluentIcons.location_20_regular,
                            label: _e.place!,
                            onTap: _pickPlace,
                            onRemove: () {
                              _placeTouched = true;
                              setState(() => _e.place = null);
                              _changed();
                            },
                          ),
                        if (_e.feeling != null)
                          InfoChip(
                            icon: FluentIcons.circle_16_filled,
                            lead: FeelingBadge.of(_e.feeling!, size: 14),
                            label: _e.feeling!.label,
                            onTap: _pickFeeling,
                            onRemove: () => _setFeeling(null),
                          ),
                        if (_e.big != null)
                          InfoChip(
                            icon: FluentIcons.tree_evergreen_20_regular,
                            label: 'A big day: ${_e.big!.label.toLowerCase()}',
                            onTap: _pickBig,
                            onRemove: () {
                              setState(() => _e.big = null);
                              _changed();
                            },
                          ),
                      ],
                    ),
                  ),
                ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(24, 18, 24, 24),
                  children: [
                    TextField(
                      controller: _text,
                      focusNode: _focus,
                      maxLines: null,
                      minLines: 6,
                      keyboardType: TextInputType.multiline,
                      textCapitalization: TextCapitalization.sentences,
                      style: Txt.serif(19, height: 1.65),
                      decoration: InputDecoration(
                        hintText: memory ? 'What do you remember?' : 'What stayed with you today?',
                        hintStyle: Txt.serif(19, height: 1.65, color: Tone.faint),
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
                    if (_e.photos.isNotEmpty) ...[
                      const SizedBox(height: 18),
                      SizedBox(
                        height: 104,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          children: [
                            for (final p in _e.photos)
                              Padding(
                                padding: const EdgeInsets.only(right: 10),
                                child: Semantics(
                                  button: true,
                                  label: 'Photo',
                                  child: GestureDetector(onTap: () => _photoMenu(p), child: DiaryPhoto(p, width: 104, height: 104, cacheWidth: 312)),
                                ),
                              ),
                            _DashedAdd(onTap: _addPhotos),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 22),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text('With', style: Txt.sans(13, color: Tone.faint)),
                        for (final p in people)
                          PersonChip(
                            p,
                            onTap: () => Navigator.push(context, PersonPage.route(p.id)),
                            onRemove: () {
                              setState(() {
                                _e.people.remove(p.id);
                                _hints.removed(p.id);
                              });
                              _changed();
                            },
                          ),
                        Pill(
                          filled: false,
                          onTap: _pickPeople,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(FluentIcons.add_16_regular),
                              const SizedBox(width: 6),
                              Text('Someone', style: Txt.sans(14, color: Tone.sub)),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Container(
                decoration: const BoxDecoration(
                  color: Tone.bar,
                  border: Border(top: BorderSide(color: Tone.rule)),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SuggestionRow(
                      date: _hints.date(_e),
                      people: _hints.people(_store, _e),
                      feelings: _hints.feelings(_e),
                      onFeeling: (w) {
                        setState(() => _e.feeling = Suggestions.withWord(_e.feeling, w));
                        _changed();
                      },
                      onDate: (d) {
                        _hints.dateSet = true;
                        _setDate(d);
                      },
                      onPerson: (p) {
                        setState(() => _e.people.add(p.id));
                        _changed();
                      },
                      onNotNow: () => setState(() => _hints.notNow(_store, _e)),
                    ),
                    Row(
                      children: [
                        RoundButton(icon: FluentIcons.camera_24_regular, label: 'Add photo', color: Tone.soft, size: 48, onTap: _addPhotos),
                        RoundButton(icon: FluentIcons.person_add_24_regular, label: 'Tag someone', color: Tone.soft, size: 48, onTap: _pickPeople),
                        RoundButton(icon: FluentIcons.emoji_24_regular, label: 'How did it feel', color: Tone.soft, size: 48, onTap: _pickFeeling),
                        RoundButton(icon: FluentIcons.location_24_regular, label: 'Place', color: Tone.soft, size: 48, onTap: _pickPlace),
                        if (_store.settings[valleyKey] == true || _e.big != null)
                          RoundButton(icon: FluentIcons.tree_evergreen_20_regular, label: 'A big day', color: Tone.soft, size: 48, onTap: _pickBig),
                        if (!plot) const Spacer(),
                        // Within reach of your thumb, just over the keyboard.
                        if (plot)
                          Expanded(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerRight,
                              child: Semantics(
                                button: true,
                                child: Material(
                                  color: Tone.amber,
                                  shape: const StadiumBorder(),
                                  child: InkWell(
                                    customBorder: const StadiumBorder(),
                                    onTap: _done,
                                    child: Container(
                                      height: 48,
                                      padding: const EdgeInsets.symmetric(horizontal: 20),
                                      alignment: Alignment.center,
                                      child: Text(_isNew ? 'Plant it' : 'Done', style: Txt.sans(15.5, color: Tone.onAmber, weight: FontWeight.w600)),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          )
                        else
                          savedNote,
                      ],
                    ),
                  ],
                ),
              ),
    ];
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _commit();
      },
      child: Scaffold(
        backgroundColor: plot ? Colors.transparent : null,
        body: plot
            ? LayoutBuilder(
                builder: (context, box) => SafeArea(
                  bottom: false,
                  child: Column(
                    children: [
                      header,
                      // The plot, in the valley behind.
                      SizedBox(height: (box.maxHeight * .3 - 40).clamp(70, 230)),
                      Expanded(
                        child: Material(
                          color: Tone.page,
                          clipBehavior: Clip.antiAlias,
                          borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
                          child: SafeArea(top: false, child: Column(children: [const SizedBox(height: 10), ...rest])),
                        ),
                      ),
                    ],
                  ),
                ),
              )
            : SafeArea(child: Column(children: [header, ...rest])),
      ),
    );
  }
}

class _DashedAdd extends StatelessWidget {
  const _DashedAdd({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: 'Add a photo',
    child: GestureDetector(
      onTap: onTap,
      child: CustomPaint(
        painter: _Dashes(),
        child: const SizedBox(width: 104, height: 104, child: Icon(FluentIcons.add_24_regular, color: Tone.sub)),
      ),
    ),
  );
}

class _Dashes extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final rr = RRect.fromRectAndRadius((Offset.zero & size).deflate(.75), const Radius.circular(14));
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = const Color(0xFF3A3D4C);
    for (final m in (Path()..addRRect(rr)).computeMetrics()) {
      for (var d = 0.0; d < m.length; d += 9) {
        canvas.drawPath(m.extractPath(d, d + 5), p);
      }
    }
  }

  @override
  bool shouldRepaint(_Dashes old) => false;
}
