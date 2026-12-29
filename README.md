# Me

**Me - Diary and Life.** A private diary, and your life and your people as lines. Android only
for now (minSdk 34, 64-bit ARM phones: releases are built for arm64 only). Package
`dev.amaan.diary`.

It started as the diary inside AMN; `git log` keeps that history (brought over with
`git filter-repo`).

```
lib/
  main.dart               Opens straight into the diary; quickNote, the pencil's entry point
  diary/                  Diary: Today, Write, Browse, entries, settings and backup
    lines/                Lines: layout, animated painter, People and connection sheets
    ai/                   AI on this phone: feeling suggestions and Talk it through
  update/                 Updates from GitHub Releases and Shorebird (package:self_updater)
android/app/src/main/kotlin/dev/amaan/diary/
  MainActivity.kt         The me/diary and me/backup channels
  QuickNoteActivity.kt    The quick note over the home screen
  NoteWidget.kt           The pencil widget
  DriveBackup.kt          Google Drive backup (WorkManager)
  LocalBackup.kt          The copy in Documents/Me
  Ai.kt                   The feelings model (LiteRT)
  Talk.kt                 The chat model for Talk it through (LiteRT-LM)
```

## Run

```
flutter run
flutter test
```

## The diary

Three tabs:

- **Diary**: write about today, or place an old memory as roughly as you remember it (a day,
  a month, a year or "around").
- **Life**: your life and your people, drawn as animated lines. Partners twine together, children
  branch off their parents, and memories light up on the line of whoever was there, or on yours.
  Every memory has a stretch of its own (`lib/diary/lines/room.dart`).
- **Browse**: search, a calendar, and filters by person, place, photos and feeling.

Or all of it as a valley you walk through (`lib/diary/valley/`): Settings has a 2D | 3D switch.

**Write in diary**: the pencil widget (1×1), or "Write in diary" when you hold Me's icon, opens a
card over the home screen with the keyboard up: write, add photos, people, a feeling or a place,
and Save (or Back, or a tap outside) puts it in the diary without opening Me.
`QuickNoteActivity` runs the Dart entry point `quickNote` (`lib/diary/quick_note.dart`) in its
own engine, so it never holds the diary in memory alongside the app. The note is written to
`diary/inbox/<id>.json`; if Me has the diary open it takes the note in at once (`me/diary`),
otherwise the card does, and asks for a backup. Anything left in the inbox is taken in the next
time the diary opens.

## AI on this phone

Opt-in, phone by phone, and nothing leaves the phone. Models are downloaded only after you
choose them, kept in `files/ai/` and left out of Android's backup.

- **Feelings**: suggested as you write, by a 36 MB model (tool/ai/README.md).
- **Talk it through**: a chat about your day and your diary with a model you pick from a short
  list (lib/diary/ai/talk_models.dart, tests in tool/ai/chat/README.md). The guardrails are Dart,
  not the model: crisis words get helplines (lib/diary/ai/guard.dart), "be my therapist" gets
  the app's own answer, and replies that claim to be a person or a therapist are replaced. After
  a while it may suggest saying hi to someone from a happier entry (lib/diary/ai/nudge.dart).
  Talks are saved only on the phone.

How Talk it through stays quick (Talk.kt):

- It runs on the phone's graphics chip when it can, and falls back to the processor for good
  (for that model) if a load or the first reply fails, or the app dies twice trying. On the
  graphics chip Gemma also uses its drafter (speculative decoding); on the processor the drafter
  was slower, so it's off there, and only the quick cores are used.
- The prompt is read as the talk opens (`prefillPrefaceOnInit`), not when you send, and the
  recent entries in it are kept to about 1600 characters (lib/diary/ai/talk_prompt.dart).
- After each reply the phone says how full the 4096-token window is; past 3000 the talk starts
  again with what was said lately.
- Models download over four connections, in 32 MB pieces that resume where each stopped
  (lib/diary/ai/download.dart), and are checked with the phone's own SHA-256.
- `adb logcat -s 'Talk:*'` shows load times and, for each reply, the prompt and writing speed
  in tokens a second. Never words. The same numbers can show under each reply: Settings → AI on
  this phone → Speed details (off by default, per phone, kept in `files/ai/talk.json`).

## Backup

Everything is stored on the phone in the app's private storage (`diary/diary.json`, plus a
`photos/` folder). **Settings → Back up to Google Drive** works like WhatsApp's backup: pick a
Google account once, and Me keeps a copy in that account's Drive, in the hidden app folder
only Me can see (`drive.appdata` scope). `DriveBackup.kt` does the work through WorkManager,
so it runs with the app closed: after you write (the default), daily, weekly or monthly, on
Wi-Fi unless mobile data is allowed. Each photo is uploaded once; after that a backup sends the
new `diary.json`. Signing in on a new phone finds the backup and offers to restore it.

There's also a copy on the phone, on unless turned off (`LocalBackup.kt`): one zip in
`Documents/Me`, saved a little after you write. Me adds it through MediaStore, which needs no
permission, and files added that way stay when Me is uninstalled. After a reinstall the file
belongs to no app, so **Restore from this phone** opens the file picker at `Documents/Me`; the
file restored there is the one kept up to date from then on.

**Moving over from AMN:** Restore from this phone also takes AMN's backup
(`Documents/AMN/AMN diary backup.zip`, the same format); the picker opens there when Me has no
copy of its own yet. Me never writes to AMN's file: after restoring it, Me makes its own in
`Documents/Me`. (AMN's Google Drive backup is AMN's alone: Drive's app folder belongs to one app.)

Google sign-in needs an Android OAuth client in Google Cloud for `dev.amaan.diary`, one for each
signing key's SHA-1 (the release key, and the debug key for local builds), with the Drive API
turned on.

The diary text (not the photos) is also part of Android's own Google backup
(`data_extraction_rules.xml`).

## Crash and speed reports

The app sends crash and speed reports to Sentry (sentry.io, org `amaan-personal`, project
`me-diary`, EU region), on unless turned off in **Settings → Reports**. `lib/telemetry/` does it:

- **Errors and crashes**: Dart errors, Kotlin crashes, native C++ crashes (the AI libraries),
  and freezes (ANRs). Errors the app gets past are reported too, with where they happened
  (`Telemetry.error`): an unreadable diary file, a model that won't load, a failed download.
- **Screens**: every page route is named (`/diary/write`, `/diary/talk`…), and the Diary, Life
  and Browse tabs count as screens. Each one is timed as it opens, with its slow and frozen
  frames; app start is timed too.
- **Memory**: app memory and the phone's free memory, grouped by screen, every 30 s and on each
  screen (metrics `app.memory`, `phone.memory.free`). Android's low-memory warnings are counted,
  and the first one in each run is reported with what was using memory.
- **AI**: each Talk model load (`ai.talk.load`: GPU or CPU, load and prefill time, memory
  added) and each reply (`ai.talk.reply`: time to first word, tokens a second, window use,
  memory, heat). Also the feelings model's load and runs, model downloads (size, speed), the
  weather and place lookups, and the update check.

Every report passes through `scrub.dart` before it leaves the phone. It drops tap, console and
web-request breadcrumbs, cuts error messages to their first line, removes query strings (the
weather link has a rough location) and long quoted text, and keeps only a random report ID as
"who". There are no screenshots, view hierarchies or replays, and no diary text, names, places
or chats. `test/telemetry/scrub_test.dart` checks this.

**Settings → Phone health** shows the same numbers on the phone itself, whether reports are on
or off. It has memory now and at its peak, heat, battery, smoothness since the app opened, the
heaviest screens, recent problems and AI runs, and the phone's report ID, so a friend can say
which phone is theirs. "Tell the developer something" sends a typed note as Sentry feedback.

Release builds report as `production`. Debug builds report only with
`--dart-define=SENTRY_DEBUG=true`. Use `--dart-define=SENTRY_ENVIRONMENT=test` for emulator
runs, so they stay out of the real numbers. Patches are tagged `patch`, and phones are tagged
`phone.ram` (`4 GB`, `8 GB`…).

Two traps, both met: Sentry 10.8 starts in "streaming" mode, where `startTransaction` does
nothing, so `Telemetry.configure` sets `traceLifecycle` to `static`
(`test/telemetry/sentry_options_test.dart` keeps it). And Sentry's health-check filter drops
any timing named like `*/health`, so the Phone health route is `/diary/phone-health`.

## Updates

Me updates itself without a store (`lib/update/`, package `self_updater`), like AMN:

- **Release** (native changes, new APK): bump `version` in `pubspec.yaml`, write
  `docs/releases/<version>.md`, then `git tag v<version> && git push origin v<version>`.
  `.github/workflows/release.yml` builds a Shorebird release, signs it with Me's key and
  publishes `me-<version>.apk` on GitHub Releases.
- **Patch** (Dart-only changes): add a `## Patch <n>` section to
  `docs/releases/<version>-patches.md`, push, then Actions → Patch → Run workflow.

Secrets: `ME_KEYSTORE_BASE64`, `ME_KEYSTORE_PASSWORD`, `ME_KEY_ALIAS`, `ME_KEY_PASSWORD` and
`SHOREBIRD_TOKEN`. The release key is `~/keystores/me-release.jks`, its password beside it;
`ME_CERT_SHA256` in `release.yml` is its certificate's SHA-256.

`SHOREBIRD_TOKEN` is an API key of the Shorebird organization's "GitHub Actions" service
account ([console](https://console.shorebird.dev) → Settings → Service accounts → API keys). Make
a new one before it expires. (Signing in by GitHub's OIDC token instead needs a paid Shorebird
plan.)

The workflows build with Flutter 3.50.2. Only APKs from Shorebird releases accept patches, so
install one from GitHub Releases rather than a local build.

## Licences

Literata and Inter (SIL OFL 1.1) and Fluent UI System Icons (MIT): see `third_party/`.
