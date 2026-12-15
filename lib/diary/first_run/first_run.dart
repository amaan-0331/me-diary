import 'dart:async';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../handoff.dart';
import '../lines/assistant.dart';
import '../lines/check_people.dart';
import '../lines/engine.dart';
import '../lines/layout.dart';
import '../lines/lines_page.dart';
import '../model.dart';
import '../store.dart';
import '../theme.dart';
import '../when_sheet.dart';
import '../widgets.dart';
import 'entry_step.dart';
import 'people_step.dart';
import 'sample_family.dart';
import 'step_page.dart';

/// Whether a diary should start with the welcome: nobody has written in it
/// and it hasn't been through the welcome before.
bool needsWelcome(DiaryStore store) => store.settings['welcomed'] != true && store.entries.isEmpty;

enum FirstStep { welcome, family, you, people, assistant, check, entry, life }

/// The first time Me opens: a made-up family plays, then you, your people
/// (tapped in, from family, or talked through with an assistant), a first
/// entry, and your life with it lit up. [onDone] opens the diary.
class FirstRun extends StatefulWidget {
  const FirstRun({super.key, required this.onDone});

  final VoidCallback onDone;

  @override
  State<FirstRun> createState() => _FirstRunState();
}

class _FirstRunState extends State<FirstRun> {
  var _step = FirstStep.welcome;
  final _back = <FirstStep>[];

  /// The list being checked, and where it came from.
  String _text = '';
  String _source = '';

  /// Where to go once it's added: You after family's people, People after
  /// an assistant's.
  FirstStep _after = FirstStep.people;

  /// The chat app the assistant step opened (a package), or null for one
  /// picked from the share sheet.
  String? _app;

  /// A list on the clipboard that was already checked or turned down, not
  /// to be offered again.
  String? _seen;

  /// On the family question: waiting for what they sent.
  bool _waitingForFamily = false;

  String? _entryId;
  StreamSubscription<HandoffEvent>? _events;

  @override
  void initState() {
    super.initState();
    _events = Handoff.events.listen(_onEvent);
    // Something shared to Me before it opened.
    _takeShared();
  }

  @override
  void dispose() {
    _events?.cancel();
    super.dispose();
  }

  void _go(FirstStep s, {bool remember = true}) {
    if (s == _step) return;
    if (remember) _back.add(_step);
    setState(() => _step = s);
  }

  bool get _canTakeList => switch (_step) {
        FirstStep.family || FirstStep.you || FirstStep.people || FirstStep.assistant => true,
        _ => false,
      };

  Future<void> _onEvent(HandoffEvent e) async {
    if (!mounted) return;
    switch (e) {
      case HandoffEvent.shared:
        await _takeShared();
      case HandoffEvent.focus:
        // Only while waiting for a list: no reading the clipboard otherwise.
        if (_step == FirstStep.assistant || (_step == FirstStep.family && _waitingForFamily)) {
          // The clipboard can be read a moment after focus comes back.
          await Future<void>.delayed(const Duration(milliseconds: 250));
          await _fromClipboard(quiet: true);
        }
    }
  }

  Future<void> _takeShared() async {
    final text = await Handoff.takeShared();
    if (text == null || !mounted || !_canTakeList) return;
    // Android doesn't say which app shared it.
    _check(text, 'Shared to Me');
  }

  String? get _appName => _app == null ? null : Handoff.assistants[_app];

  Future<void> _fromClipboard({bool quiet = false}) async {
    final text = await Handoff.clipboard();
    if (!mounted) return;
    if (!Handoff.looksLikeList(text) || text == _seen) {
      if (!quiet) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('The list isn’t on the clipboard yet. Copy the code block it gave you, then come back.'),
        ));
      }
      return;
    }
    final family = FamilyFileHint.isFamily(text!);
    _check(text, family ? 'Found on your clipboard' : 'Found ${_appName ?? 'the assistant'}’s list on your clipboard');
  }

  void _check(String text, String source) {
    _seen = text;
    _text = text;
    _source = source;
    _after = FamilyFileHint.isFamily(text) ? FirstStep.you : FirstStep.people;
    _waitingForFamily = false;
    _go(FirstStep.check);
  }

  void _finish() {
    DiaryScope.read(context).setSetting('welcomed', true);
    widget.onDone();
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          if (_waitingForFamily && _step == FirstStep.family) return setState(() => _waitingForFamily = false);
          if (_back.isNotEmpty) setState(() => _step = _back.removeLast());
        },
        child: Scaffold(
          body: SafeArea(
            bottom: false,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 260),
              child: KeyedSubtree(key: ValueKey(_step), child: _page()),
            ),
          ),
        ),
      );

  Widget _page() => switch (_step) {
        FirstStep.welcome => _Welcome(onStart: () => _go(FirstStep.family)),
        FirstStep.family => _family(),
        FirstStep.you => _You(onNext: () => _go(FirstStep.people)),
        FirstStep.people => PeopleStep(
            onAssistant: _toAssistant,
            onNext: () => _go(FirstStep.entry),
          ),
        FirstStep.assistant => _assistant(),
        FirstStep.check => CheckPeople(
            text: _text,
            source: _source,
            // Everyone added shows on the step it goes back to.
            onAdded: (_) {
              _back.clear();
              _go(_after, remember: false);
            },
            onWrong: () => setState(() => _step = _back.isEmpty ? FirstStep.people : _back.removeLast()),
          ),
        FirstStep.entry => EntryStep(
            onSaved: (id) {
              _entryId = id;
              _go(FirstStep.life);
            },
            onSkip: () {
              _entryId = null;
              _go(FirstStep.life);
            },
          ),
        FirstStep.life => _Life(entryId: _entryId, onOpen: _finish),
      };

  // The family question ---------------------------------------------------

  Widget _family() => StepPage(
        caps: 'BEFORE YOU START',
        title: _waitingForFamily ? 'Bring in what they sent' : 'Does someone in your family already use Me?',
        sub: _waitingForFamily
            ? 'In Me, they tap People, then Send yours. Open what they sent you, then share it to Me, or copy it and come back here.'
            : 'They can send you their people, so you don’t type the family in again.',
        body: _waitingForFamily
            ? [
                const HowStep(n: 1, text: 'Open their message.'),
                const HowStep(n: 2, text: 'Share it to Me, or copy all of it.'),
                const HowStep(n: 3, text: 'Come back here. Me picks it up, and you say which one is you.'),
                const SizedBox(height: 4),
                Text('Only names, dates and who’s who come across. Never anyone’s entries.', style: Txt.sans(12.5, color: Tone.faint, height: 1.45)),
              ]
            : [
                ChoiceCard(
                  icon: FluentIcons.people_community_24_regular,
                  title: 'Yes, they sent me their people',
                  sub: 'Names, dates, who’s who. No entries, ever.',
                  onTap: () => setState(() => _waitingForFamily = true),
                ),
                const SizedBox(height: 12),
                ChoiceCard(
                  icon: FluentIcons.person_24_regular,
                  title: 'No, I’m the first',
                  sub: 'Start with you. You can send yours to them later.',
                  onTap: () => _go(FirstStep.you),
                ),
              ],
        bottom: _waitingForFamily
            ? [
                BigButton(label: 'I’ve copied it', icon: FluentIcons.clipboard_paste_24_regular, onTap: _fromClipboard),
                TextButton(
                  onPressed: () => setState(() => _waitingForFamily = false),
                  child: Text('Back', style: Txt.sans(14, color: Tone.sub)),
                ),
              ]
            : const [],
      );

  // With an assistant ------------------------------------------------------

  /// Hands the instructions to [app] (null: the share sheet) and waits for
  /// the list to come back.
  Future<void> _toAssistant(String? app) async {
    final text = assistantInstructions(DiaryScope.read(context));
    // Copied too, for an app that opens without them.
    await Clipboard.setData(ClipboardData(text: text));
    _app = app;
    _go(FirstStep.assistant);
    await Handoff.send(text, app: app);
  }

  Widget _assistant() {
    final name = _appName;
    return StepPage(
      caps: 'STEP 2 OF 3 · WITH ${(name ?? 'an assistant').toUpperCase()}',
      title: 'Talk it through, then bring the list back',
      body: [
        HowStep(n: 1, text: 'Answer its questions about your family and friends.'),
        const HowStep(n: 2, text: 'When it gives you the list, copy it, or share it to Me.'),
        const HowStep(n: 3, text: 'Come back here. Me picks it up, and you check everyone.'),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), border: Border.all(color: Tone.edge)),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'If the questions didn’t come up, paste them in: they’re copied.',
                  style: Txt.sans(12.5, color: Tone.sub, height: 1.4),
                ),
              ),
              RoundButton(
                icon: FluentIcons.copy_20_regular,
                label: 'Copy the instructions',
                color: Tone.soft,
                size: 40,
                onTap: () async {
                  await Clipboard.setData(ClipboardData(text: assistantInstructions(DiaryScope.read(context))));
                  HapticFeedback.selectionClick();
                },
              ),
              RoundButton(
                icon: FluentIcons.share_android_20_regular,
                label: 'Share the instructions',
                color: Tone.soft,
                size: 40,
                onTap: () => Handoff.send(assistantInstructions(DiaryScope.read(context))),
              ),
            ],
          ),
        ),
      ],
      bottom: [
        BigButton(label: 'I’ve copied it', icon: FluentIcons.clipboard_paste_24_regular, onTap: _fromClipboard),
        const SizedBox(height: 10),
        if (_app != null)
          BigButton(
            label: 'Open $name again',
            primary: false,
            onTap: () async {
              final text = assistantInstructions(DiaryScope.read(context));
              if (!await Handoff.open(_app!)) await Handoff.send(text, app: _app);
            },
          ),
        TextButton(
          onPressed: () => setState(() => _step = _back.isEmpty ? FirstStep.people : _back.removeLast()),
          child: Text('Add them myself instead', style: Txt.sans(14, color: Tone.sub)),
        ),
      ],
    );
  }
}

/// Telling family's people from an assistant's list without reading it all.
abstract final class FamilyFileHint {
  static bool isFamily(String text) => RegExp(r'"me"\s*:\s*"people"').hasMatch(text);
}

// Welcome -------------------------------------------------------------------

class _Welcome extends StatefulWidget {
  const _Welcome({required this.onStart});

  final VoidCallback onStart;

  @override
  State<_Welcome> createState() => _WelcomeState();
}

class _WelcomeState extends State<_Welcome> {
  late final LinesData _data = buildLines(sampleFamily());
  // From just before Noor was born, so the family is already there and it
  // reaches now in about ten seconds.
  late final LinesController _c = LinesController(data: _data, zoom: .5, nowRatio: .22, at: _data.nowT - 31);

  @override
  void initState() {
    super.initState();
    // Plays once, from the oldest line to now.
    Future<void>.delayed(const Duration(milliseconds: 500), () {
      if (mounted) _c.setPlaying(true);
    });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Stack(
              children: [
                Positioned.fill(child: ExcludeSemantics(child: LinesView(controller: _c, interactive: false))),
                // Room for the words over the lines.
                const Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  height: 64,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Tone.page, Color(0x00121319)])),
                    ),
                  ),
                ),
                Positioned(
                  top: 16,
                  left: 24,
                  right: 24,
                  child: Row(
                    children: [
                      Text('WELCOME TO ME', style: Txt.caps(color: Tone.amber, size: 11.5)),
                      const Spacer(),
                      Container(
                        height: 26,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(color: const Color(0xD9121319), borderRadius: BorderRadius.circular(13), border: Border.all(color: Tone.edge)),
                        child: Text('A made-up family', style: Txt.sans(11, color: Tone.sub, weight: FontWeight.w600)),
                      ),
                    ],
                  ),
                ),
                // Fades the lines into the words below.
                const Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: 80,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x00121319), Tone.page])),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(24, 8, 24, 16 + MediaQuery.viewPaddingOf(context).bottom),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Your life, and the people in it', style: Txt.serif(30, height: 1.2)),
                const SizedBox(height: 10),
                Text(
                  'Write about your days. Each memory lights up where it happened, next to whoever was there.',
                  style: Txt.sans(15, color: Tone.sub, height: 1.5),
                ),
                const SizedBox(height: 24),
                BigButton(label: 'Start yours', onTap: widget.onStart),
                const SizedBox(height: 12),
                Text(
                  'Me sends crash and speed reports, never what you write. You can turn them off in Settings.',
                  textAlign: TextAlign.center,
                  style: Txt.sans(12, color: Tone.faint, height: 1.45),
                ),
              ],
            ),
          ),
        ],
      );
}

// You -------------------------------------------------------------------------

class _You extends StatefulWidget {
  const _You({required this.onNext});

  final VoidCallback onNext;

  @override
  State<_You> createState() => _YouState();
}

class _YouState extends State<_You> {
  late final TextEditingController _name;
  FuzzyDate? _born;

  @override
  void initState() {
    super.initState();
    final you = DiaryScope.read(context).you;
    _name = TextEditingController(text: you.name == 'You' ? '' : you.name);
    _born = you.since;
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _pickBorn() async {
    FocusScope.of(context).unfocus();
    final pick = await pickWhen(
      context,
      initial: _born ?? FuzzyDate.year(DateTime.now().year - 30),
      title: 'When were you born?',
      subtitle: 'A year is enough. You can make it exact later.',
      secondary: 'Rather not say',
      secondaryValue: null,
      done: 'Set',
    );
    if (pick == null || !mounted) return;
    setState(() => _born = pick.date);
  }

  void _next() {
    final store = DiaryScope.read(context);
    final you = store.you
      ..name = _name.text.trim()
      ..since = _born;
    store.putPerson(you);
    widget.onNext();
  }

  @override
  Widget build(BuildContext context) {
    final store = DiaryScope.of(context);
    final name = _name.text.trim();
    final draft = DiaryStore.draft(store);
    draft.putPerson(draft.you
      ..name = name.isEmpty ? 'You' : name
      ..since = _born);
    return StepPage(
      top: LinesPreview(data: buildLines(draft), focus: {draft.you.id}, height: 190),
      caps: 'STEP 1 OF 3 · YOU',
      title: 'What should Me call you?',
      body: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(color: Tone.card, borderRadius: BorderRadius.circular(16), border: Border.all(color: Tone.edge)),
          child: TextField(
            controller: _name,
            textCapitalization: TextCapitalization.words,
            style: Txt.sans(17),
            decoration: InputDecoration(border: InputBorder.none, hintText: 'Your name', hintStyle: Txt.sans(17, color: Tone.faint)),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _born == null ? _pickBorn() : null,
          ),
        ),
        const SizedBox(height: 24),
        Text('When were you born?', style: Txt.sans(15, weight: FontWeight.w600)),
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerLeft,
          child: Pill(
            onTap: _pickBorn,
            height: 40,
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(FluentIcons.calendar_ltr_20_regular, color: _born == null ? Tone.sub : Tone.amber),
              const SizedBox(width: 8),
              Text(_born?.label ?? 'Pick a year', style: Txt.sans(15, weight: FontWeight.w500)),
            ]),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          name.isEmpty
              ? 'A year is enough. You can make it exact later.'
              : '$name${_born == null ? '' : ', from ${_born!.year}'}. Everyone you add next appears beside you.',
          style: Txt.sans(13, color: Tone.faint, height: 1.45),
        ),
      ],
      bottom: [BigButton(label: 'Next', onTap: name.isEmpty ? null : _next)],
    );
  }
}

// Your life ---------------------------------------------------------------------

class _Life extends StatelessWidget {
  const _Life({required this.entryId, required this.onOpen});

  final String? entryId;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final store = DiaryScope.of(context);
    final entry = entryId == null ? null : store.entry(entryId!);
    final who = [for (final id in entry?.people ?? const <String>[]) ?store.person(id)];
    final others = store.people.where((p) => !p.isYou && p.name.trim().isNotEmpty).length;
    final you = store.you;
    final age = you.since == null ? null : DateTime.now().year - you.since!.year;
    final names = [for (final p in who) '${p.called}’s'];
    final lit = switch (names.length) {
      0 => 'on your line',
      1 => 'on your line and ${names.first}',
      2 => 'on your line, ${names.first} and ${names.last}',
      _ => 'on your line and theirs',
    };
    return StepPage(
      top: LinesPreview(data: buildLines(store), focus: {you.id, for (final p in who) p.id}, height: MediaQuery.sizeOf(context).height * .45, live: false),
      caps: [
        'YOUR LIFE',
        if (age != null) 'You’re $age',
        if (others > 0) others == 1 ? '1 person' : '$others people',
      ].join(' · '),
      title: entry != null ? 'Your first memory is here' : 'Your life starts here',
      sub: entry != null
          ? 'Tonight’s entry glows $lit. Each day you write about fills this in a little more.'
          : 'Each day you write about fills this in a little more. Write when you’re ready.',
      bottom: [BigButton(label: 'Open my diary', onTap: onOpen)],
    );
  }
}
