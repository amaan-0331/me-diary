// The valley with nothing over it, for the picture on Settings' 3D card. Take
// a screenshot of each light and hand them to tool/look_shots.py.
//
// `adb push` a file called "try" into the app's own files folder with "day",
// "dusk" or "night" in it, then how tall for its width ("dusk 1.3"; .85 if left out), and
// start again for each. Build it under another application id, away from a
// real diary.
import 'dart:io';

import 'package:flutter_scene/scene.dart';
import 'package:material_ui/material_ui.dart';
import 'package:me_diary/diary/valley/air.dart';
import 'package:me_diary/diary/valley/chunk.dart';
import 'package:me_diary/diary/valley/eye.dart';
import 'package:me_diary/diary/valley/land.dart';
import 'package:me_diary/diary/valley/motion.dart';
import 'package:me_diary/diary/valley/on.dart';
import 'package:me_diary/diary/valley/world.dart';
import 'package:path_provider/path_provider.dart';

import 'diary_mock.dart' show mockDiary;

/// Down from the top, clear of the phone's own status bar.
const top = 60.0;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await ValleyGate.start();
  if (ValleyGate.state.value == ValleyState.crashed) await ValleyGate.again();
  final asked = File('${(await getExternalStorageDirectory())?.path}/try');
  final words = (asked.existsSync() ? asked.readAsStringSync().trim() : 'dusk').split(' ');
  runApp(_Shot(Hour.values.byName(words.first), double.parse(words.elementAtOrNull(1) ?? '.85')));
}

class _Shot extends StatefulWidget {
  const _Shot(this.light, this.tall);

  final Hour light;
  final double tall;

  @override
  State<_Shot> createState() => _ShotState();
}

class _ShotState extends State<_Shot> with TickerProviderStateMixin {
  late final _m = Motion(this, () {}, onStep: () {});
  late final _world = ValleyWorld(ValleyMap.of(mockDiary()), Look(widget.light), onReady: () => setState(() {}));
  late final _eye = Eye(_world, _m);
  final _air = Air();

  @override
  void initState() {
    super.initState();
    _m
      ..count = _world.stops.length
      ..jump(0);
    // As sharp as the screen, however long that takes.
    _world.scene.renderScale = 1;
    createTicker((_) => setState(() {})).start();
  }

  @override
  Widget build(BuildContext context) {
    ValleyGate.drawn();
    _air
      ..wake()
      ..advance(1 / 60, Sky.clear);
    final z = _world.zAt(0), cam = _eye.camera;
    _world
      ..feel(_air, z, 0)
      ..draw(z, cam.position);
    final wide = MediaQueryData.fromView(View.of(context)).size.width;
    return Directionality(
      textDirection: TextDirection.ltr,
      child: ColoredBox(
        color: const Color(0xFF000000),
        child: Align(
          alignment: Alignment.topCenter,
          child: Padding(
            padding: const EdgeInsets.only(top: top),
            child: SizedBox(width: wide, height: wide * widget.tall, child: SceneView(_world.scene, cameraBuilder: (_) => cam)),
          ),
        ),
      ),
    );
  }
}
