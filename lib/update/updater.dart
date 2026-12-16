import 'package:self_updater/self_updater.dart';

import '../diary/ai/talk_engine.dart';

/// Keeps Me up to date without a store (package:self_updater). At startup
/// (update_flow.dart) Me looks for:
///
/// - **a new APK** on GitHub Releases (native changes). The release workflow publishes
///   `me-<version>.apk` on tag `v<version>`; it's installed over Me, which then opens again.
/// - **a Shorebird patch** (Dart-only changes). Shorebird's own background download is off
///   (`auto_update: false` in shorebird.yaml), so a patch is only applied when you agree.
///
/// Patch notes are the `## Patch <n>` sections the patch workflow adds to its version's GitHub
/// release (tool/release_notes.sh).
final updater = SelfUpdater(
  repo: 'amaan-0331/me-diary',
  apkAsset: 'me-{version}.apk',
  appName: 'Me',
  // "Me updated to <version> · Tap to open", without a sound.
  updatedNotification: const UpdatedNotification(
    channelId: 'me_updated',
    sound: false,
  ),
);

/// Whether this is a Samsung, whose Auto Blocker stops updates. Asked through the Talk channel,
/// the one that already knows the phone's name ("samsung SM-S928B").
Future<bool> onSamsung() async => (await TalkEngine.device())?.name.toLowerCase().startsWith('samsung') ?? false;
