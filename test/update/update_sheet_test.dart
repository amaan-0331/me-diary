// Renders the update sheet with notes from several versions and patches. With SHOTS=<dir> set,
// it also saves each state as a PNG there:
//   SHOTS=/tmp/shots flutter test test/update/update_sheet_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:me_diary/diary/theme.dart';
import 'package:me_diary/update/update_flow.dart';
import 'package:me_diary/update/updater.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:self_updater/self_updater.dart';
// The same notes logic the updater uses, to build what the sheet shows.
// ignore: implementation_imports
import 'package:self_updater/src/release.dart' show changesSince;

Future<void> _fonts() async {
  Future<void> load(String family, List<String> files) async {
    final l = FontLoader(family);
    for (final f in files) {
      l.addFont(rootBundle.load(f));
    }
    await l.load();
  }

  await load('Inter', [
    'assets/fonts/Inter-Regular.ttf',
    'assets/fonts/Inter-Medium.ttf',
    'assets/fonts/Inter-SemiBold.ttf',
  ]);
  await load('Literata', ['assets/fonts/Literata-Regular.ttf', 'assets/fonts/Literata-Medium.ttf']);
  await load('packages/fluentui_system_icons/FluentSystemIcons-Regular', [
    'packages/fluentui_system_icons/fonts/FluentSystemIcons-Regular.ttf',
  ]);
}

final _shots = Platform.environment['SHOTS'];
final _key = GlobalKey();

Future<void> _shot(WidgetTester t, String name) async {
  if (_shots == null) return;
  await t.runAsync(() async {
    final b = _key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final img = await b.toImage(pixelRatio: 2);
    final png = await img.toByteData(format: ui.ImageByteFormat.png);
    Directory(_shots!).createSync(recursive: true);
    File('$_shots/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
  });
}

Release _release(String version, String notes) => Release(
      version: version,
      tag: 'v$version',
      notes: notes,
      apk: ApkAsset(name: 'me-$version.apk', url: '', size: 0),
    );

final _releases = [
  _release(
    '0.6.0',
    '## New\n\n- **Let an AI assistant fill in your Lines.** Copy the instructions, paste them into a chat, and paste its reply back.\n- **Family links that follow.** A sibling becomes your parents\' child too.\n\n## Patch 1\n\n- Fixed something after 0.6.0.\n\n## Install\n\nDownload it below.',
  ),
  _release(
    '0.5.0',
    '## New\n\n- **Google Drive backup**, the way WhatsApp does it.\n\n## Patch 2\n\n- People search finds nicknames.\n\n## Patch 1\n\n- Fixed dates before 1970.\n\n## Install\n\nDownload it below.',
  ),
  _release('0.4.0', '- Updates on start.\n\n## Install\n\nDownload it below.'),
];

void main() {
  setUpAll(_fonts);

  Future<void> sheet(WidgetTester t, {required String version, required int patch, Release? release, bool samsung = false, Size size = const Size(390, 844)}) async {
    t.view.physicalSize = size * 3;
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    updater
      ..installed = Installed(
        version: version,
        buildNumber: 1,
        patch: patch == 0 ? null : patch, // Shorebird reports no patch, not patch 0
        installer: 'dev.amaan.diary',
        selfInstalled: true,
      )
      ..release = release
      ..patchAvailable = release == null
      ..changes = changesSince(_releases, version: version, patch: patch, upTo: release?.version);
    await t.pumpWidget(
      RepaintBoundary(
        key: _key,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: diaryTheme(),
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: Material(
                color: Tone.card,
                shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
                child: UpdateSheet(samsung: samsung),
              ),
            ),
          ),
        ),
      ),
    );
    await t.pump(const Duration(milliseconds: 500));
  }

  testWidgets('a new version lists every version and patch since the installed one', (t) async {
    await sheet(t, version: '0.5.0', patch: 1, release: _releases.first);
    expect(find.text('Me 0.6.0'), findsOneWidget); // the title
    expect(find.text('ME 0.6.0'), findsOneWidget); // the first heading
    expect(find.text('ME 0.5.0 · PATCH 2'), findsOneWidget);
    expect(find.text('ME 0.5.0 · PATCH 1'), findsNothing); // already running
    expect(find.text('ME 0.6.0 · PATCH 1'), findsNothing); // offered once 0.6.0 runs
    expect(find.text('People search finds nicknames.'), findsOneWidget);
    expect(t.takeException(), isNull);
    await _shot(t, 'update-version');
  });

  testWidgets('a patch lists the patches this install is missing', (t) async {
    await sheet(t, version: '0.5.0', patch: 0);
    expect(find.text('A quick fix'), findsOneWidget);
    expect(find.text('ME 0.5.0 · PATCH 2'), findsOneWidget);
    expect(find.text('ME 0.5.0 · PATCH 1'), findsOneWidget);
    expect(t.takeException(), isNull);
    await _shot(t, 'update-patches');
  });

  testWidgets('one patch needs no heading', (t) async {
    await sheet(t, version: '0.5.0', patch: 1);
    expect(find.textContaining('PATCH'), findsNothing);
    expect(find.text('People search finds nicknames.'), findsOneWidget);
    await _shot(t, 'update-one-patch');
  });

  group('when Android stops the install', () {
    const blocked = 'INSTALL_FAILED_ABORTED: Self update is blocked by unknown source package';

    // What the plugin sends when the install session ends.
    Future<void> stopped(WidgetTester t, String message) async {
      await t.binding.defaultBinaryMessenger.handlePlatformMessage(
        'self_updater',
        const StandardMethodCodec().encodeMethodCall(MethodCall('installStatus', {'status': 'cancelled', 'message': message})),
        (_) {},
      );
      await t.pumpAndSettle();
    }

    tearDown(() {
      updater
        ..phase = UpdatePhase.idle
        ..error = null
        ..stoppedBy = null
        ..stoppedMessage = null;
    });

    testWidgets('a Samsung is told about Auto Blocker before, and when it stops the update', (t) async {
      await sheet(t, version: '0.5.0', patch: 1, release: _releases.first, samsung: true);
      expect(find.textContaining('turn it off first'), findsOneWidget);
      await _shot(t, 'update-samsung');
      await stopped(t, blocked);
      expect(find.textContaining('turn it off first'), findsNothing);
      expect(find.textContaining('Samsung’s Auto Blocker stopped the update'), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
      expect(t.takeException(), isNull);
      await _shot(t, 'update-auto-blocker');
    });

    testWidgets('other phones and patches hear nothing about Auto Blocker', (t) async {
      await sheet(t, version: '0.5.0', patch: 1, release: _releases.first);
      expect(find.textContaining('Auto Blocker'), findsNothing);
      await sheet(t, version: '0.5.0', patch: 0, samsung: true);
      expect(find.textContaining('Auto Blocker'), findsNothing);
    });

    testWidgets('the longest message fits a small phone with large text', (t) async {
      t.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      await sheet(t, version: '0.5.0', patch: 1, release: _releases.first, samsung: true, size: const Size(360, 640));
      expect(t.takeException(), isNull);
      await stopped(t, 'INSTALL_FAILED_ABORTED: Session was abandoned');
      expect(t.takeException(), isNull);
      expect(find.text('Try again').hitTestable(), findsOneWidget);
      await _shot(t, 'update-small');
    });

    testWidgets('Play Protect, a cancel and anything else each say so', (t) async {
      await sheet(t, version: '0.5.0', patch: 1, release: _releases.first);
      await stopped(t, 'INSTALL_FAILED_VERIFICATION_FAILURE: Install not allowed for file:///data/app/vmdl1.tmp');
      expect(find.textContaining('Google Play Protect stopped the update'), findsOneWidget);
      await _shot(t, 'update-play-protect');
      await stopped(t, 'INSTALL_FAILED_ABORTED: User rejected permissions');
      expect(find.text('The update was cancelled'), findsOneWidget);
      await stopped(t, 'INSTALL_FAILED_VERIFICATION_FAILURE: Verifier rejected the installation');
      expect(find.textContaining('couldn’t check who makes Me'), findsOneWidget);
      await stopped(t, 'INSTALL_FAILED_ABORTED: Session was abandoned');
      expect(find.textContaining('Android says: INSTALL_FAILED_ABORTED: Session was abandoned'), findsOneWidget);
      expect(find.textContaining('Auto Blocker'), findsNothing);
      await _shot(t, 'update-stopped');
    });
  });

  testWidgets('a patch without notes falls back to a plain line', (t) async {
    await sheet(t, version: '0.4.0', patch: 0);
    expect(find.text('A small fix for this version of Me.'), findsOneWidget);
    await _shot(t, 'update-no-notes');
  });
}
