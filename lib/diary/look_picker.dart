import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'store.dart';
import 'theme.dart';
import 'valley/on.dart';
import 'valley/valley_intro.dart';
import 'valley/valley_page.dart' show valleyHour;

/// Settings: 2D or 3D, with a picture of the one you have (from
/// tool/look_shots.dart; the valley in the light you'd find it in). 2D is the
/// pages and tabs, which every phone has; 3D is the valley, whose introduction
/// comes first the first time.
class LookPicker extends StatelessWidget {
  const LookPicker({super.key, required this.store, required this.state});

  final DiaryStore store;
  final ValleyState state;

  void _flat() {
    HapticFeedback.selectionClick();
    // They've been there: next time it's one tap.
    if (store.settings[valleyKey] == true && state == ValleyState.ready) store.setSetting(valleySeenKey, true);
    store.setSetting(valleyKey, null);
  }

  Future<void> _deep(BuildContext context) async {
    HapticFeedback.selectionClick();
    if (store.settings[valleySeenKey] == true) {
      // Asked for by hand: worth another try, whatever happened before.
      if (state != ValleyState.ready) await ValleyGate.again();
      return store.setSetting(valleyKey, true);
    }
    final nav = Navigator.of(context);
    if (await nav.push(ValleyIntro.route()) != true) return;
    store
      ..setSetting(valleySeenKey, true)
      ..setSetting(valleyKey, true);
    // Straight there.
    nav.popUntil((r) => r.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    final asked = store.settings[valleyKey] == true, cant = asked && (state == ValleyState.unsupported || state == ValleyState.crashed), deep = asked && !cant;
    final art = deep ? valleyHour(store, DateTime.now()).name : 'pages', still = MediaQuery.disableAnimationsOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(24)),
          // A hairline, or the pages would melt into this one.
          foregroundDecoration: BoxDecoration(borderRadius: BorderRadius.circular(24), border: Border.all(color: const Color(0x24FFFFFF))),
          child: AspectRatio(
            aspectRatio: 1 / .85,
            child: ColoredBox(
              color: Tone.card,
              child: AnimatedSwitcher(
                duration: still ? Duration.zero : const Duration(milliseconds: 520),
                switchInCurve: Curves.easeOutCubic,
                // The new one comes in over the old, settling into place.
                transitionBuilder: (child, on) => FadeTransition(
                  opacity: on,
                  child: ScaleTransition(scale: Tween(begin: 1.06, end: 1.0).animate(on), child: child),
                ),
                child: Image.asset(
                  'assets/looks/$art.webp',
                  key: ValueKey(art),
                  fit: BoxFit.cover,
                  width: double.infinity,
                  height: double.infinity,
                  filterQuality: FilterQuality.medium,
                  excludeFromSemantics: true,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            const SizedBox(width: 4),
            Expanded(child: Text(deep ? 'Your life as a valley' : 'Your life as pages', style: Txt.serif(19, height: 1.25))),
            const SizedBox(width: 12),
            _Switch(deep: deep, still: still, onFlat: deep || asked ? _flat : null, onDeep: deep ? null : () => cant ? ValleyGate.again() : _deep(context)),
          ],
        ),
        if (cant)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 0, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    state == ValleyState.unsupported ? 'This phone can’t draw 3D.' : '3D stopped twice while opening.',
                    style: Txt.sans(13, color: Tone.sub, height: 1.45),
                  ),
                ),
                TextButton(onPressed: ValleyGate.again, child: const Text('Try it again')),
              ],
            ),
          ),
      ],
    );
  }
}

/// 2D | 3D, with the amber sliding under the one you have.
class _Switch extends StatelessWidget {
  const _Switch({required this.deep, required this.still, required this.onFlat, required this.onDeep});

  final bool deep, still;
  final VoidCallback? onFlat, onDeep;

  static const _wide = 66.0, _high = 48.0;

  @override
  Widget build(BuildContext context) {
    final quick = still ? Duration.zero : const Duration(milliseconds: 280);
    Widget side(String name, bool on, VoidCallback? tap) => Semantics(
          container: true,
          inMutuallyExclusiveGroup: true,
          checked: on,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: tap,
            child: SizedBox(
              width: _wide,
              height: _high,
              child: Center(
                child: AnimatedDefaultTextStyle(
                  duration: quick,
                  style: Txt.sans(16, weight: FontWeight.w600, color: on ? Tone.onAmber : Tone.sub),
                  child: Text(name, textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.4)),
                ),
              ),
            ),
          ),
        );
    return DecoratedBox(
      decoration: BoxDecoration(color: Tone.card, borderRadius: BorderRadius.circular(_high / 2)),
      child: Stack(
        children: [
          AnimatedPositioned(
            duration: quick,
            curve: Curves.easeOutCubic,
            left: deep ? _wide + 4 : 4,
            top: 4,
            width: _wide - 8,
            height: _high - 8,
            child: DecoratedBox(decoration: BoxDecoration(color: Tone.amber, borderRadius: BorderRadius.circular(_high / 2))),
          ),
          Row(mainAxisSize: MainAxisSize.min, children: [side('2D', !deep, onFlat), side('3D', deep, onDeep)]),
        ],
      ),
    );
  }
}
