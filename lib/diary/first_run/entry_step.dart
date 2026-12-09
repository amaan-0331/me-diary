import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../feeling.dart';
import '../here.dart';
import '../model.dart';
import '../sheets.dart';
import '../store.dart';
import '../theme.dart';
import '../widgets.dart';
import 'step_page.dart';

/// Step 3: a first entry, about today. The write page's own pieces (how it
/// felt, the place, who was there, a photo), all optional. [onSaved] gets
/// the new entry's id.
class EntryStep extends StatefulWidget {
  const EntryStep({super.key, required this.onSaved, required this.onSkip});

  final ValueChanged<String> onSaved;
  final VoidCallback onSkip;

  @override
  State<EntryStep> createState() => _EntryStepState();
}

class _EntryStepState extends State<EntryStep> {
  final _text = TextEditingController();
  final _now = DateTime.now();
  late final Entry _e = Entry(
    id: DiaryStore.newId(),
    date: FuzzyDate.of(_now),
    minute: _now.hour * 60 + _now.minute,
    written: _now,
  );
  bool _placeTouched = false;

  @override
  void initState() {
    super.initState();
    _fillHere();
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _fillHere() async {
    final here = await Here.now(ask: true);
    if (!mounted) return;
    setState(() {
      _e.weather ??= here.weather;
      if (!_placeTouched) _e.place ??= here.place;
    });
  }

  /// The keyboard stays down once a sheet closes.
  void _unfocus() => FocusManager.instance.primaryFocus?.unfocus();

  Future<void> _photo() async {
    _unfocus();
    final names = await addPhotos(context);
    if (names.isEmpty || !mounted) return;
    setState(() => _e.photos.addAll(names));
  }

  Future<void> _people() async {
    _unfocus();
    final ids = await pickPeople(context, _e.people);
    if (ids == null || !mounted) return;
    setState(() => _e.people = ids);
  }

  Future<void> _feeling() async {
    _unfocus();
    final m = await pickFeeling(context, _e.feeling);
    if (m == null || !mounted) return;
    setState(() => _e.feeling = m.$1);
  }

  Future<void> _place() async {
    _unfocus();
    final p = await pickPlace(context, _e.place);
    if (p == null || !mounted) return;
    _placeTouched = true;
    setState(() => _e.place = p.$1);
  }

  bool get _ok => _text.text.trim().isNotEmpty || _e.photos.isNotEmpty;

  void _save() {
    _e.text = _text.text.trim();
    DiaryScope.read(context).putEntry(_e);
    widget.onSaved(_e.id);
  }

  @override
  Widget build(BuildContext context) {
    final store = DiaryScope.of(context);
    final head = ['Today', clock(context, _e.minute!), if (_e.weather != null) _e.weather!.label()].join(' · ');
    final who = [for (final id in _e.people) ?store.person(id)];
    return StepPage(
      caps: 'STEP 3 OF 3 · YOUR FIRST ENTRY',
      title: 'Now, about today',
      sub: 'A line or two is plenty. This is where the habit starts.',
      body: [
        Container(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
          decoration: BoxDecoration(color: Tone.card, borderRadius: BorderRadius.circular(20), border: Border.all(color: Tone.edge)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(head, style: Txt.sans(12.5, color: Tone.sub)),
              TextField(
                controller: _text,
                minLines: 4,
                maxLines: 9,
                textCapitalization: TextCapitalization.sentences,
                style: Txt.serif(17, height: 1.55),
                decoration: InputDecoration(border: InputBorder.none, hintText: 'What happened today?', hintStyle: Txt.serif(17, color: Tone.faint)),
                onChanged: (_) => setState(() {}),
              ),
              if (_e.feeling != null || _e.place != null || who.isNotEmpty || _e.photos.isNotEmpty) ...[
                const SizedBox(height: 4),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (_e.feeling case final f?)
                      InfoChip(
                        icon: FluentIcons.circle_16_filled,
                        lead: FeelingBadge.of(f, size: 14),
                        label: f.label,
                        onTap: _feeling,
                        onRemove: () => setState(() => _e.feeling = null),
                      ),
                    if (_e.place case final p?)
                      InfoChip(
                        icon: FluentIcons.location_20_regular,
                        label: p,
                        onTap: _place,
                        onRemove: () => setState(() {
                          _placeTouched = true;
                          _e.place = null;
                        }),
                      ),
                    for (final p in who)
                      InfoChip(
                        icon: FluentIcons.person_20_regular,
                        lead: Dot(p.color, size: 9),
                        label: p.called,
                        onTap: _people,
                        onRemove: () => setState(() => _e.people = [..._e.people]..remove(p.id)),
                      ),
                    if (_e.photos.isNotEmpty)
                      InfoChip(
                        icon: FluentIcons.image_20_regular,
                        label: _e.photos.length == 1 ? '1 photo' : '${_e.photos.length} photos',
                        onRemove: () => setState(() => _e.photos = []),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 6),
              Row(
                children: [
                  RoundButton(icon: FluentIcons.camera_24_regular, label: 'Add photo', color: Tone.soft, size: 48, onTap: _photo),
                  RoundButton(icon: FluentIcons.person_add_24_regular, label: 'Tag someone', color: Tone.soft, size: 48, onTap: _people),
                  RoundButton(icon: FluentIcons.emoji_24_regular, label: 'How did it feel', color: Tone.soft, size: 48, onTap: _feeling),
                  RoundButton(icon: FluentIcons.location_24_regular, label: 'Place', color: Tone.soft, size: 48, onTap: _place),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Text('How it felt, where you were, a photo, who was there. All optional.', style: Txt.sans(12.5, color: Tone.faint, height: 1.45)),
      ],
      bottom: [
        BigButton(label: 'Save it', onTap: _ok ? _save : null),
        TextButton(onPressed: widget.onSkip, child: Text('Not tonight', style: Txt.sans(14, color: Tone.sub))),
      ],
    );
  }
}
