import 'dart:io';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:image_picker/image_picker.dart';

import 'model.dart';
import 'store.dart';
import 'theme.dart';
import 'widgets.dart';

Future<T?> _sheet<T>(BuildContext context, Widget child) => showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => Padding(padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom), child: child),
    );

Widget _title(String title, [String? sub]) => Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Txt.serif(24, height: 1.25)),
          if (sub != null) ...[const SizedBox(height: 4), Text(sub, style: Txt.sans(14, color: Tone.sub, height: 1.5))],
        ],
      ),
    );

// Who was there ------------------------------------------------------------

/// Pick the people an entry is about. New names can be added on the spot.
Future<List<String>?> pickPeople(BuildContext context, List<String> selected) =>
    _sheet(context, _PeopleSheet(selected: selected));

class _PeopleSheet extends StatefulWidget {
  const _PeopleSheet({required this.selected});

  final List<String> selected;

  @override
  State<_PeopleSheet> createState() => _PeopleSheetState();
}

class _PeopleSheetState extends State<_PeopleSheet> {
  late final Set<String> _on = {...widget.selected};
  final _q = TextEditingController();

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  void _add(PersonGroup group) {
    final store = DiaryScope.read(context);
    final p = store.addPerson(_q.text, group: group);
    setState(() {
      _on.add(p.id);
      _q.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final store = DiaryScope.of(context);
    final q = _q.text.trim().toLowerCase();
    final people = [for (final p in store.people) if (!p.isYou && (q.isEmpty || p.name.toLowerCase().contains(q))) p]
      ..sort((a, b) {
        final c = (_on.contains(b.id) ? 1 : 0) - (_on.contains(a.id) ? 1 : 0);
        return c != 0 ? c : store.entriesWith(b.id).length.compareTo(store.entriesWith(a.id).length);
      });
    final exact = store.people.any((p) => p.name.toLowerCase() == q);
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SheetHandle(),
          _title('Who was there?'),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 6),
            child: SearchField(controller: _q, hint: 'Search, or type a new name', onChanged: (_) => setState(() {})),
          ),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: [
                if (q.isNotEmpty && !exact) ...[
                  _NewPersonRow(name: _q.text.trim(), group: PersonGroup.family, onTap: () => _add(PersonGroup.family)),
                  _NewPersonRow(name: _q.text.trim(), group: PersonGroup.friend, onTap: () => _add(PersonGroup.friend)),
                ],
                for (final p in people)
                  _CheckRow(
                    color: p.color,
                    title: p.name,
                    sub: store.describe(p),
                    on: _on.contains(p.id),
                    onTap: () => setState(() => _on.contains(p.id) ? _on.remove(p.id) : _on.add(p.id)),
                  ),
                if (people.isEmpty && q.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text('Nobody here yet. Type a name to add someone.', style: Txt.sans(14, color: Tone.sub)),
                  ),
              ],
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(20, 10, 20, 16 + MediaQuery.viewPaddingOf(context).bottom),
            child: BigButton(label: 'Done', onTap: () => Navigator.pop(context, [for (final p in store.people) if (_on.contains(p.id)) p.id])),
          ),
        ],
      ),
    );
  }
}

class _NewPersonRow extends StatelessWidget {
  const _NewPersonRow({required this.name, required this.group, required this.onTap});

  final String name;
  final PersonGroup group;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Tone.amber, width: 1.5)),
                child: const Icon(FluentIcons.add_12_regular, size: 13, color: Tone.amber),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text.rich(
                  TextSpan(children: [
                    const TextSpan(text: 'Add '),
                    TextSpan(text: name, style: Txt.sans(15, weight: FontWeight.w600)),
                    TextSpan(text: group == PersonGroup.family ? ' as family' : ' as a friend'),
                  ]),
                  style: Txt.sans(15, color: Tone.amber),
                ),
              ),
            ],
          ),
        ),
      );
}

class _CheckRow extends StatelessWidget {
  const _CheckRow({required this.color, required this.title, this.sub, required this.on, required this.onTap});

  final Color color;
  final String title;
  final String? sub;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        checked: on,
        child: Material(
          color: on ? Tone.amberWash : Colors.transparent,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: on ? Tone.amber : Colors.transparent, width: 1.5)),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: onTap,
            child: Container(
              constraints: const BoxConstraints(minHeight: 54),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  Dot(color, size: 12),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: Txt.sans(15, weight: FontWeight.w500)),
                        if (sub != null) Text(sub!, style: Txt.sans(12, color: Tone.sub)),
                      ],
                    ),
                  ),
                  Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: on ? Tone.amber : Colors.transparent,
                      border: Border.all(color: on ? Tone.amber : Tone.handle, width: 1.5),
                    ),
                    child: on ? const Icon(FluentIcons.checkmark_12_filled, size: 13, color: Tone.onAmber) : null,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}

/// A row to choose one thing in a list, with a tick: used for people in
/// "Add a connection" too.
class ChoiceRow extends StatelessWidget {
  const ChoiceRow({super.key, required this.color, required this.title, this.sub, required this.on, required this.onTap});

  final Color color;
  final String title;
  final String? sub;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => _CheckRow(color: color, title: title, sub: sub, on: on, onTap: onTap);
}

// How it felt --------------------------------------------------------------

/// Null when dismissed; `(null)` to clear.
Future<(Mood?,)?> pickMood(BuildContext context, Mood? current) => _sheet(
      context,
      Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SheetHandle(),
          _title('How did it feel?', 'One word is plenty.'),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
            child: LayoutBuilder(
              builder: (context, box) {
                final w = (box.maxWidth - 8) / 2;
                return Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final m in Mood.values)
                      SizedBox(
                        width: w,
                        child: Material(
                          color: m == current ? Tone.amberWash : Tone.page,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                            side: BorderSide(color: m == current ? Tone.amber : Tone.edge, width: m == current ? 1.5 : 1),
                          ),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(14),
                            onTap: () => Navigator.pop(context, (m,)),
                            child: SizedBox(
                              height: 52,
                              child: Row(
                                children: [
                                  const SizedBox(width: 14),
                                  Dot(m.color, size: 12, glow: true),
                                  const SizedBox(width: 12),
                                  Text(m.label, style: Txt.sans(15, weight: FontWeight.w500)),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(20, 16, 20, 16 + MediaQuery.viewPaddingOf(context).bottom),
            child: current == null
                ? BigButton(label: 'Cancel', primary: false, onTap: () => Navigator.pop(context))
                : BigButton(label: 'No mood', primary: false, onTap: () => Navigator.pop(context, (null,))),
          ),
        ],
      ),
    );

// Where --------------------------------------------------------------------

/// Null when dismissed; `(null)` to clear.
Future<(String?,)?> pickPlace(BuildContext context, String? current) => _sheet(context, _PlaceSheet(current: current));

class _PlaceSheet extends StatefulWidget {
  const _PlaceSheet({this.current});

  final String? current;

  @override
  State<_PlaceSheet> createState() => _PlaceSheetState();
}

class _PlaceSheetState extends State<_PlaceSheet> {
  late final _c = TextEditingController(text: widget.current);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _done([String? v]) {
    final s = (v ?? _c.text).trim();
    Navigator.pop(context, (s.isEmpty ? null : s,));
  }

  @override
  Widget build(BuildContext context) {
    final places = DiaryScope.read(context).places().take(8).toList();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SheetHandle(),
        _title('Where were you?'),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
          child: Container(
            height: 48,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(color: Tone.page, borderRadius: BorderRadius.circular(14), border: Border.all(color: Tone.edge)),
            child: Row(
              children: [
                const Icon(FluentIcons.location_20_regular, size: 20, color: Tone.sub),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _c,
                    autofocus: true,
                    textCapitalization: TextCapitalization.sentences,
                    onSubmitted: _done,
                    style: Txt.sans(15),
                    decoration: InputDecoration(isDense: true, hintText: 'Nana’s house, the coast, home…', hintStyle: Txt.sans(15, color: Tone.faint)),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (places.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
            child: Wrap(spacing: 8, runSpacing: 8, children: [for (final p in places) Pill(filled: false, onTap: () => _done(p), child: Text(p))]),
          ),
        Padding(
          padding: EdgeInsets.fromLTRB(20, 18, 20, 16 + MediaQuery.viewPaddingOf(context).bottom),
          child: Row(
            children: [
              Expanded(
                child: widget.current == null
                    ? BigButton(label: 'Cancel', primary: false, onTap: () => Navigator.pop(context))
                    : BigButton(label: 'Remove place', primary: false, onTap: () => Navigator.pop(context, (null,))),
              ),
              const SizedBox(width: 10),
              Expanded(child: BigButton(label: 'Set place', onTap: _done)),
            ],
          ),
        ),
      ],
    );
  }
}

// Photos -------------------------------------------------------------------

/// Camera or gallery, then copies the photos into the diary. Returns their
/// names in the diary's photo folder.
Future<List<String>> addPhotos(BuildContext context) async {
  final source = await _sheet<ImageSource>(
    context,
    Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SheetHandle(),
        _title('Add a photo'),
        const SizedBox(height: 8),
        for (final (src, icon, label) in const [
          (ImageSource.gallery, FluentIcons.image_multiple_24_regular, 'Choose from your photos'),
          (ImageSource.camera, FluentIcons.camera_24_regular, 'Take a photo'),
        ])
          Builder(
            builder: (context) => ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 20),
              leading: Icon(icon, color: Tone.soft),
              title: Text(label, style: Txt.sans(15)),
              onTap: () => Navigator.pop(context, src),
            ),
          ),
        SizedBox(height: 12 + MediaQuery.viewPaddingOf(context).bottom),
      ],
    ),
  );
  if (source == null || !context.mounted) return const [];
  final store = DiaryScope.read(context);
  final picker = ImagePicker();
  try {
    final files = source == ImageSource.camera
        ? [?await picker.pickImage(source: ImageSource.camera, maxWidth: 2400, maxHeight: 2400, imageQuality: 85)]
        : await picker.pickMultiImage(maxWidth: 2400, maxHeight: 2400, imageQuality: 85);
    return [for (final f in files) await store.addPhoto(File(f.path))];
  } catch (e) {
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Couldn’t add that photo ($e)')));
    return const [];
  }
}
