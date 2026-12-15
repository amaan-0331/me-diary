import 'dart:async';
import 'dart:math' as math;

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'feeling.dart';
import 'here.dart';
import 'model.dart';
import 'sheets.dart';
import 'store.dart';
import 'suggestion_row.dart';
import 'theme.dart';
import 'widgets.dart';

/// A quick note from the home screen's pencil widget (QuickNoteActivity):
/// a card over whatever was on screen, with the keyboard already up. Write,
/// add a photo, someone, how it felt or where, then Save, Back or a tap
/// outside, and you're back where you were. Me never opens.
///
/// It runs in its own small Flutter engine, so it never holds the diary in
/// memory at the same time as the app. The note goes to the diary's inbox
/// (`diary/inbox/<id>.json`); then the app takes it in if it has the diary
/// open, or this takes it in itself and asks for a backup.
class QuickNoteApp extends StatefulWidget {
  const QuickNoteApp({super.key});

  @override
  State<QuickNoteApp> createState() => _QuickNoteAppState();
}

class _QuickNoteAppState extends State<QuickNoteApp> {
  DiaryStore? _store;

  @override
  void initState() {
    super.initState();
    // Only read: the pickers need your people and places.
    DiaryStore.open(saves: false).then((s) {
      if (mounted) setState(() => _store = s);
    });
  }

  @override
  Widget build(BuildContext context) {
    final store = _store;
    if (store == null) return const SizedBox.shrink();
    // Above the app, as in Me itself: the pickers open as routes of their own.
    return DiaryScope(
      store: store,
      child: MaterialApp(
        title: 'Write in diary',
        debugShowCheckedModeBanner: false,
        theme: diaryTheme(),
        color: Tone.amber,
        home: const QuickNotePage(),
      ),
    );
  }
}

class QuickNotePage extends StatefulWidget {
  const QuickNotePage({super.key});

  @override
  State<QuickNotePage> createState() => _QuickNotePageState();
}

class _QuickNotePageState extends State<QuickNotePage> with SingleTickerProviderStateMixin {
  static const _channel = MethodChannel('me/quick');

  late final DiaryStore _store = DiaryScope.read(context);
  late final Set<String> _known = {for (final p in _store.people) p.id};
  late final Entry _e;
  final _text = TextEditingController();
  final _focus = FocusNode();
  late final _show = AnimationController(vsync: this, duration: const Duration(milliseconds: 320), reverseDuration: const Duration(milliseconds: 180));
  late final _life = AppLifecycleListener(onHide: _keepDraft);
  bool _closing = false;
  bool _focusedOnce = false;
  final _hints = Suggestions();
  Timer? _suggestSoon, _feelSoon;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _e = Entry(id: DiaryStore.newId(), date: FuzzyDate.of(now), minute: now.hour * 60 + now.minute, written: now);
    _text.addListener(() {
      final was = _e.isEmpty;
      _e.text = _text.text;
      if (was != _e.isEmpty) setState(() {});
      _suggestSoon?.cancel();
      _suggestSoon = Timer(const Duration(milliseconds: 300), () {
        if (mounted && !_closing) setState(() => _hints.read(_store, _e.text));
      });
      _feelSoon?.cancel();
      _feelSoon = Timer(const Duration(milliseconds: 800), () async {
        if (await _hints.feel(_e.text, _e) && mounted && !_closing) setState(() {});
      });
    });
    _known; // Everyone there before this note, so the ones added for it stand out.
    _life;
    _channel.setMethodCallHandler(_onCall);
    _show.forward();
    _fillHere();
  }

  /// The weather and place where you are, as on the write page.
  Future<void> _fillHere() async {
    final here = await Here.now(ask: true);
    // Moved to another day meanwhile: today's weather isn't that day's.
    if (!mounted || _closing || !_isToday) return;
    setState(() {
      _e.weather = here.weather;
      if (!_placeTouched && here.place != null) _e.place = here.place;
    });
  }

  bool _placeTouched = false;

  bool get _isToday => _e.date.sameDay(DateTime.now());

  /// A suggested day: not now, so no time, and today's weather and place
  /// (unless you chose the place) don't belong to it.
  void _setDate(FuzzyDate d) {
    _hints.dateSet = true;
    setState(() {
      _e
        ..date = d
        ..minute = null
        ..weather = null;
      if (!_placeTouched) _e.place = null;
    });
  }

  @override
  void dispose() {
    _channel.setMethodCallHandler(null);
    _suggestSoon?.cancel();
    _feelSoon?.cancel();
    _life.dispose();
    _show.dispose();
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Android ignores the keyboard asked for before the window has focus,
  /// which it gets only once the card is up: ask again then.
  Future<Object?> _onCall(MethodCall call) async {
    if (call.method == 'focused' && !_closing && mounted && !_focusedOnce) {
      _focusedOnce = true;
      // Focus again from scratch, as a tap on the text would.
      _focus.unfocus();
      await WidgetsBinding.instance.endOfFrame;
      if (mounted && !_closing) _focus.requestFocus();
    }
    return null;
  }

  /// Anyone added from the people picker for this note.
  List<Person> get _newPeople => [for (final p in _store.people) if (!_known.contains(p.id) && _e.people.contains(p.id)) p];

  Future<void> _toInbox() => _store.putInInbox(_e.copy()..edited = DateTime.now(), people: _newPeople);

  /// Leaving for the photo picker, or for the home screen: keep what's
  /// written so far, in case Android closes this meanwhile.
  void _keepDraft() {
    if (_closing || _e.isEmpty) return;
    _toInbox();
  }

  /// Save, Back or a tap outside: into the diary if there's anything in it.
  Future<void> _close() async {
    if (_closing) return;
    _closing = true;
    _focus.unfocus();
    final saved = !_e.isEmpty;
    final hiding = _show.reverse();
    try {
      if (saved) {
        await _toInbox();
        final taken = await _channel.invokeMethod<bool>('handOff') ?? false;
        if (!taken) {
          // The app doesn't have the diary open: take the note in here.
          await DiaryStore.open();
          await _channel.invokeMethod('backUpSoon');
        }
      } else {
        _store.dropFromInbox(_e.id);
        _store.dropPhotos(_e.photos);
      }
    } catch (e) {
      // It's still in the inbox; the diary takes it in when it next opens.
      debugPrint('Quick note: $e');
    }
    await hiding;
    await _channel.invokeMethod('close', {'saved': saved});
  }

  // Things to add -------------------------------------------------------

  /// Sheets close the keyboard; bring it back after.
  Future<void> _then(Future<void> Function() pick) async {
    await pick();
    if (mounted && !_closing) _focus.requestFocus();
  }

  Future<void> _addPhotos() => _then(() async {
    final names = await addPhotos(context);
    if (names.isEmpty || !mounted) return;
    setState(() => _e.photos.addAll(names));
  });

  Future<void> _pickPeople() => _then(() async {
    final ids = await pickPeople(context, _e.people);
    if (ids == null || !mounted) return;
    setState(() => _e.people = ids);
  });

  Future<void> _pickFeeling() => _then(() async {
    final m = await pickFeeling(context, _e.feeling);
    if (m == null || !mounted) return;
    _hints.feelingChanged(_e.feeling, m.$1);
    setState(() => _e.feeling = m.$1);
  });

  Future<void> _pickPlace() => _then(() async {
    final p = await pickPlace(context, _e.place);
    if (p == null || !mounted) return;
    _placeTouched = true;
    setState(() => _e.place = p.$1);
  });

  void _removePhoto(String name) {
    setState(() => _e.photos.remove(name));
    _store.dropPhotos([name]);
  }

  // Building ---------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    // The card reaches the bottom of the screen; its contents sit above the
    // keyboard, or above the navigation bar when the keyboard is down.
    final bottom = math.max(mq.viewInsets.bottom, mq.viewPadding.bottom);
    final curve = CurvedAnimation(parent: _show, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
    final people = _e.people.map(_store.person).whereType<Person>().toList();
    final when = _e.minute == null
        ? relativeDay(_e.date)
        : 'Today · ${clock(context, _e.minute!)}${_e.weather == null ? '' : ' · ${_e.weather!.label()}'}';
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(statusBarColor: Colors.transparent, systemNavigationBarColor: Colors.transparent),
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _close();
        },
        child: Scaffold(
          backgroundColor: Colors.transparent,
          resizeToAvoidBottomInset: false,
          body: Stack(
            children: [
              // The home screen shows through, dimmed; a tap there saves and closes.
              Positioned.fill(
                child: Semantics(
                  button: true,
                  label: 'Save and close',
                  child: GestureDetector(
                    onTap: _close,
                    child: FadeTransition(opacity: curve, child: const ColoredBox(color: Color(0x8C08090C))),
                  ),
                ),
              ),
              Align(
                alignment: Alignment.bottomCenter,
                child: SlideTransition(
                  position: Tween(begin: const Offset(0, .25), end: Offset.zero).animate(curve),
                  child: FadeTransition(
                    opacity: curve,
                    child: Container(
                      constraints: BoxConstraints(maxHeight: mq.size.height - mq.viewPadding.top - 24),
                      decoration: const BoxDecoration(
                        color: Tone.card,
                        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
                        boxShadow: Lift.sheet,
                      ),
                      padding: EdgeInsets.only(bottom: bottom),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const SheetHandle(),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(22, 10, 22, 0),
                            child: Text(when, style: Txt.sans(13, color: Tone.faint)),
                          ),
                          Flexible(
                            child: SingleChildScrollView(
                              padding: const EdgeInsets.fromLTRB(22, 8, 22, 12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  TextField(
                                    controller: _text,
                                    focusNode: _focus,
                                    autofocus: true,
                                    minLines: 3,
                                    maxLines: null,
                                    keyboardType: TextInputType.multiline,
                                    textCapitalization: TextCapitalization.sentences,
                                    style: Txt.serif(19, height: 1.6),
                                    decoration: InputDecoration(
                                      hintText: 'What’s on your mind?',
                                      hintStyle: Txt.serif(19, height: 1.6, color: Tone.faint),
                                      contentPadding: EdgeInsets.zero,
                                    ),
                                  ),
                                  if (_e.photos.isNotEmpty) ...[
                                    const SizedBox(height: 12),
                                    SizedBox(
                                      height: 76,
                                      child: ListView(
                                        scrollDirection: Axis.horizontal,
                                        children: [
                                          for (final p in _e.photos)
                                            Padding(
                                              padding: const EdgeInsets.only(right: 8),
                                              child: _Photo(name: p, onRemove: () => _removePhoto(p)),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ],
                                  if (people.isNotEmpty || _e.feeling != null || _e.place != null) ...[
                                    const SizedBox(height: 12),
                                    Wrap(
                                      spacing: 8,
                                      runSpacing: 8,
                                      children: [
                                        for (final p in people)
                                          PersonChip(
                                            p,
                                            onTap: _pickPeople,
                                            onRemove: () => setState(() {
                                              _e.people.remove(p.id);
                                              _hints.removed(p.id);
                                            }),
                                          ),
                                        if (_e.feeling != null)
                                          InfoChip(
                                            icon: FluentIcons.circle_16_filled,
                                            lead: FeelingBadge.of(_e.feeling!, size: 14),
                                            label: _e.feeling!.label,
                                            onTap: _pickFeeling,
                                            onRemove: () {
                                              _hints.feelingChanged(_e.feeling, null);
                                              setState(() => _e.feeling = null);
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
                                            },
                                          ),
                                      ],
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                          Container(
                            decoration: const BoxDecoration(border: Border(top: BorderSide(color: Tone.rule))),
                            padding: const EdgeInsets.fromLTRB(10, 6, 14, 6),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: SuggestionRow(
                                    date: _hints.date(_e),
                                    people: _hints.people(_store, _e),
                                    feelings: _hints.feelings(_e),
                                    onFeeling: (w) => setState(() => _e.feeling = Suggestions.withWord(_e.feeling, w)),
                                    onDate: _setDate,
                                    onPerson: (p) => setState(() => _e.people.add(p.id)),
                                    onNotNow: () => setState(() => _hints.notNow(_store, _e)),
                                  ),
                                ),
                                Row(
                                  children: [
                                    RoundButton(icon: FluentIcons.camera_24_regular, label: 'Add photo', color: Tone.soft, onTap: _addPhotos),
                                    RoundButton(icon: FluentIcons.person_add_24_regular, label: 'Tag someone', color: Tone.soft, onTap: _pickPeople),
                                    RoundButton(icon: FluentIcons.emoji_24_regular, label: 'How did it feel', color: Tone.soft, onTap: _pickFeeling),
                                    RoundButton(icon: FluentIcons.location_24_regular, label: 'Place', color: Tone.soft, onTap: _pickPlace),
                                    const Spacer(),
                                    _SaveButton(on: !_e.isEmpty, onTap: _close),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SaveButton extends StatelessWidget {
  const _SaveButton({required this.on, required this.onTap});

  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: on ? 'Save to your diary' : 'Close',
    excludeSemantics: true,
    child: AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      decoration: ShapeDecoration(color: on ? Tone.amber : Tone.raised, shape: const StadiumBorder()),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: SizedBox(
              height: 40,
              child: Center(
                child: Text(on ? 'Save' : 'Close', style: Txt.sans(15, color: on ? Tone.onAmber : Tone.sub, weight: FontWeight.w600)),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _Photo extends StatelessWidget {
  const _Photo({required this.name, required this.onRemove});

  final String name;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      DiaryPhoto(name, width: 76, height: 76, radius: 12, cacheWidth: 228),
      Positioned(
        top: 4,
        right: 4,
        child: Semantics(
          button: true,
          label: 'Remove photo',
          child: GestureDetector(
            onTap: onRemove,
            child: Container(
              width: 24,
              height: 24,
              decoration: const BoxDecoration(color: Color(0xB3121319), shape: BoxShape.circle),
              child: const Icon(FluentIcons.dismiss_12_regular, size: 12, color: Tone.text),
            ),
          ),
        ),
      ),
    ],
  );
}
