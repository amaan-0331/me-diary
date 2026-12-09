import 'dart:async';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../handoff.dart';
import '../store.dart';
import '../theme.dart';
import '../widgets.dart';
import 'assistant.dart';
import 'assistant_apps.dart';
import 'layout.dart';
import 'lines_page.dart';

/// Filling in your lines with an AI assistant: copy the instructions into
/// a chat with one, answer its questions, paste its reply back. The preview
/// shows what the reply would add before anything changes.
class AssistantPage extends StatefulWidget {
  const AssistantPage({super.key});

  static Route<void> route() => diaryRoute((_) => const AssistantPage(), name: '/diary/people/assistant', sheet: true);

  @override
  State<AssistantPage> createState() => _AssistantPageState();
}

class _AssistantPageState extends State<AssistantPage> {
  final _reply = TextEditingController();
  bool _copied = false;
  Timer? _copiedTimer;

  String _read = '';
  int _rev = -1;
  AssistantReply? _plan;
  String? _error;
  LinesData? _data;
  Set<String>? _focus;

  /// In the preview: who's who, for the colours the new people will get.
  DiaryStore? _draft;
  final _ids = <String, String>{};

  List<String> _apps = const [];
  StreamSubscription<HandoffEvent>? _events;

  @override
  void initState() {
    super.initState();
    Handoff.installedAssistants().then((apps) {
      if (mounted) setState(() => _apps = apps);
    });
    _events = Handoff.events.listen((e) async {
      // Back from the chat app: its list, if it was copied or shared.
      final text = e == HandoffEvent.shared
          ? await Handoff.takeShared()
          : await Future<void>.delayed(const Duration(milliseconds: 250)).then((_) => Handoff.clipboard());
      if (!mounted || !Handoff.looksLikeList(text) || text!.trim() == _reply.text.trim()) return;
      setState(() => _reply.text = text.trim());
    });
  }

  @override
  void dispose() {
    _events?.cancel();
    _copiedTimer?.cancel();
    _reply.dispose();
    super.dispose();
  }

  /// Hands the instructions to [app] (null: the share sheet), copied too.
  Future<void> _send(String? app) async {
    final text = assistantInstructions(DiaryScope.read(context));
    await Clipboard.setData(ClipboardData(text: text));
    await Handoff.send(text, app: app);
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: assistantInstructions(DiaryScope.read(context))));
    if (!mounted) return;
    HapticFeedback.selectionClick();
    setState(() => _copied = true);
    _copiedTimer?.cancel();
    _copiedTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (!mounted || text.isEmpty) return;
    _reply.text = text;
    setState(() {});
  }

  /// Reads the reply again when it or the diary changed.
  void _refresh(DiaryStore store) {
    final text = _reply.text.trim();
    if (text == _read && store.revision == _rev && _data != null) return;
    _read = text;
    _rev = store.revision;
    _plan = null;
    _error = null;
    _focus = null;
    _draft = null;
    _ids.clear();
    if (text.isNotEmpty) {
      try {
        _plan = readReply(store, text);
      } on FormatException catch (e) {
        _error = e.message;
      }
    }
    if (_plan case final plan? when !plan.isEmpty) {
      final draft = _draft = DiaryStore.draft(store);
      _focus = plan.applyTo(draft, ids: _ids);
      _data = buildLines(draft);
    } else {
      _data = buildLines(store);
    }
  }

  void _add() {
    final plan = _plan;
    if (plan == null || plan.isEmpty) return;
    final store = DiaryScope.read(context);
    plan.applyTo(store);
    final n = plan.added.length, m = plan.changed.length + (plan.youChanges.isEmpty ? 0 : 1);
    final said = [
      if (n > 0) n == 1 ? 'Added 1 person' : 'Added $n people',
      if (m > 0) m == 1 ? 'updated 1' : 'updated $m',
      if (n == 0 && m == 0) plan.links.length == 1 ? 'Added 1 connection' : 'Added ${plan.links.length} connections',
    ].join(', ');
    final messenger = ScaffoldMessenger.maybeOf(context);
    Navigator.pop(context);
    messenger?.showSnackBar(SnackBar(content: Text(said)));
  }

  @override
  Widget build(BuildContext context) {
    final store = DiaryScope.of(context);
    _refresh(store);
    final plan = _plan;
    final others = store.people.where((p) => !p.isYou && p.name.trim().isNotEmpty).length;
    final n = plan?.added.length ?? 0;
    final changes = (plan?.changed.length ?? 0) + ((plan?.youChanges.isEmpty ?? true) ? 0 : 1);
    final action = plan == null || plan.isEmpty
        ? 'Add them'
        : n > 0
            ? (n == 1 ? 'Add 1 person' : 'Add $n people')
            : changes > 0
                ? (changes == 1 ? 'Make 1 change' : 'Make $changes changes')
                : (plan.links.length == 1 ? 'Add 1 connection' : 'Add ${plan.links.length} connections');
    return SheetScaffold(
      previewHeight: 170,
      preview: LinesPreview(data: _data!, focus: _focus),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 4, 12, 0),
            child: Row(
              children: [
                RoundButton(icon: FluentIcons.dismiss_24_regular, label: 'Close', onTap: () => Navigator.pop(context)),
                Expanded(child: Text('Ask an assistant', style: Txt.sans(14, color: Tone.sub, weight: FontWeight.w600))),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 16),
              children: [
                Text('Let an assistant ask about your people', style: Txt.serif(26, height: 1.2)),
                const SizedBox(height: 8),
                Text(
                  'Open a chat with an AI assistant and answer its questions. '
                  'When it gives you the list, copy it or share it to Me, and come back here.',
                  style: Txt.sans(14, color: Tone.sub, height: 1.5),
                ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    const Expanded(child: _Step(n: 1, title: 'Pick an assistant')),
                    Pill(
                      onTap: _copy,
                      height: 32,
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(_copied ? FluentIcons.checkmark_20_regular : FluentIcons.copy_20_regular),
                        const SizedBox(width: 6),
                        Text(_copied ? 'Copied' : 'Copy', style: Txt.sans(13, weight: FontWeight.w500)),
                      ]),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                AssistantApps(apps: _apps, onTap: _send),
                const SizedBox(height: 8),
                Text(
                  others == 0
                      ? 'Me sends nothing anywhere. What you tell the assistant stays with that assistant.'
                      : 'They list the ${others == 1 ? 'person' : '$others people'} already in your people, so the assistant can build on them. '
                          'Me sends nothing anywhere itself.',
                  style: Txt.sans(12, color: Tone.faint, height: 1.45),
                ),
                const SizedBox(height: 22),
                Row(
                  children: [
                    const Expanded(child: _Step(n: 2, title: 'Its list')),
                    Pill(
                      onTap: _paste,
                      height: 32,
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        const Icon(FluentIcons.clipboard_paste_20_regular),
                        const SizedBox(width: 6),
                        Text('Paste', style: Txt.sans(13, weight: FontWeight.w500)),
                      ]),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Container(
                  decoration: BoxDecoration(
                    color: Tone.page,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: _error != null ? const Color(0xFFF2766B) : Tone.edge),
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                  child: TextField(
                    controller: _reply,
                    minLines: 3,
                    maxLines: 7,
                    keyboardType: TextInputType.multiline,
                    autocorrect: false,
                    enableSuggestions: false,
                    style: const TextStyle(fontFamily: 'monospace', fontSize: 12, height: 1.4, color: Tone.text),
                    decoration: InputDecoration(hintText: 'The assistant’s reply', hintStyle: Txt.sans(14, color: Tone.faint)),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                if (_error case final e?) ...[
                  const SizedBox(height: 8),
                  Text(e, style: Txt.sans(13, color: const Color(0xFFF2766B), height: 1.45)),
                ],
                if (plan != null) ..._summary(store, plan),
              ],
            ),
          ),
          Container(
            decoration: const BoxDecoration(border: Border(top: BorderSide(color: Color(0xFF262833)))),
            padding: EdgeInsets.fromLTRB(20, 12, 20, 20 + MediaQuery.viewPaddingOf(context).bottom),
            child: BigButton(label: action, onTap: plan == null || plan.isEmpty ? null : _add),
          ),
        ],
      ),
    );
  }

  List<Widget> _summary(DiaryStore store, AssistantReply plan) {
    Widget heading(String s) => Padding(
          padding: const EdgeInsets.only(top: 20, bottom: 4),
          child: Text(s, style: Txt.caps(color: Tone.faint, size: 12)),
        );
    // The colour each new person gets, as in the preview.
    Color colorOf(ReplyPerson p) => p.color ?? _draft?.person(_ids[p.key] ?? '')?.color ?? Tone.sub;
    final links = plan.links.length;
    return [
      if (plan.isEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 16),
          child: Text(
            plan.already > 0 ? 'Everyone in this reply is already in your people.' : 'Nothing in this reply can be added.',
            style: Txt.sans(14, color: Tone.sub, height: 1.5),
          ),
        ),
      if (plan.youChanges.isNotEmpty) ...[
        heading('YOU'),
        _Row(color: store.you.color, title: 'You', sub: plan.youChanges.join(' · ')),
      ],
      if (plan.added.isNotEmpty) ...[
        heading('NEW · ${plan.added.length}'),
        for (final p in plan.added)
          _Row(
            color: colorOf(p),
            title: p.name,
            aka: p.nickname,
            sub: [p.summary, if (p.sameName) 'same name as someone already here'].where((s) => s.isNotEmpty).join(' · '),
          ),
      ],
      if (plan.changed.isNotEmpty) ...[
        heading('CHANGES · ${plan.changed.length}'),
        for (final p in plan.changed) _Row(color: store.person(p.existing!)?.color ?? Tone.sub, title: p.name, sub: p.changes.join(' · ')),
      ],
      if (links > 0 || plan.already > 0)
        Padding(
          padding: const EdgeInsets.only(top: 16),
          child: Text(
            [
              if (links > 0) links == 1 ? '1 new connection' : '$links new connections',
              if (plan.already > 0) '${plan.already} already there',
            ].join(' · '),
            style: Txt.sans(13, color: Tone.sub),
          ),
        ),
      if (plan.leftOut.isNotEmpty) ...[
        heading('LEFT OUT · ${plan.leftOut.length}'),
        for (final s in plan.leftOut)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(s, style: Txt.sans(13, color: Tone.sub, height: 1.4)),
          ),
        Text('Tell the assistant, and paste its new reply.', style: Txt.sans(12, color: Tone.faint, height: 1.45)),
      ],
    ];
  }
}

class _Step extends StatelessWidget {
  const _Step({required this.n, required this.title});

  final int n;
  final String title;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Container(
            width: 22,
            height: 22,
            alignment: Alignment.center,
            decoration: const BoxDecoration(color: Tone.amberWash, shape: BoxShape.circle),
            child: Text('$n', style: Txt.sans(12, color: Tone.amber, weight: FontWeight.w700)),
          ),
          const SizedBox(width: 10),
          Text(title, style: Txt.sans(15, weight: FontWeight.w600)),
        ],
      );
}

class _Row extends StatelessWidget {
  const _Row({required this.color, required this.title, this.aka, required this.sub});

  final Color color;
  final String title;
  final String? aka;
  final String sub;

  @override
  Widget build(BuildContext context) => Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(vertical: 6),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0xFF262833)))),
        child: Row(
          children: [
            Dot(color, size: 10, glow: true),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: Txt.sans(15, weight: FontWeight.w500)),
                  if (sub.isNotEmpty) ...[
                    const SizedBox(height: 1),
                    Text(sub, style: Txt.sans(12, color: Tone.sub)),
                  ],
                ],
              ),
            ),
          ],
        ),
      );
}
