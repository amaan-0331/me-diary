# Me

**Me - Diary and Life.** A private diary, and your life and your people as lines. Android only
for now (minSdk 34). Package `dev.amaan.diary`.

It started as the diary inside AMN; `git log` keeps that history (brought over with
`git filter-repo`).

```
lib/
  main.dart               Opens straight into the diary; quickNote, the pencil's entry point
  diary/                  Diary: Today, Write, Browse, entries, settings and backup
    lines/                Lines: layout, animated painter, People and connection sheets
  update/                 Updates from GitHub Releases and Shorebird (package:self_updater)
android/app/src/main/kotlin/dev/amaan/diary/
  MainActivity.kt         The me/diary and me/backup channels
  QuickNoteActivity.kt    The quick note over the home screen
  NoteWidget.kt           The pencil widget
  DriveBackup.kt          Google Drive backup (WorkManager)
  LocalBackup.kt          The copy in Documents/Me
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
- **Lines**: your life and your people as animated lines. Partners twine together, children
  branch off their parents, and tagged memories light up on each person's line.
- **Browse**: search, a calendar, and filters by person, place, photos and feeling.

**Write in diary**: the pencil widget (1×1), or "Write in diary" when you hold Me's icon, opens a
card over the home screen with the keyboard up: write, add photos, people, a feeling or a place,
and Save (or Back, or a tap outside) puts it in the diary without opening Me.
`QuickNoteActivity` runs the Dart entry point `quickNote` (`lib/diary/quick_note.dart`) in its
own engine, so it never holds the diary in memory alongside the app. The note is written to
`diary/inbox/<id>.json`; if Me has the diary open it takes the note in at once (`me/diary`),
otherwise the card does, and asks for a backup. Anything left in the inbox is taken in the next
time the diary opens.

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

## Updates

Me updates itself without a store (`lib/update/`, package `self_updater`), like AMN:

- **Release** (native changes, new APK): bump `version` in `pubspec.yaml`, write
  `docs/releases/<version>.md`, then `git tag v<version> && git push origin v<version>`.
  `.github/workflows/release.yml` builds a Shorebird release, signs it with Me's key and
  publishes `me-<version>.apk` on GitHub Releases.
- **Patch** (Dart-only changes): add a `## Patch <n>` section to
  `docs/releases/<version>-patches.md`, push, then Actions → Patch → Run workflow.

Secrets: `ME_KEYSTORE_BASE64`, `ME_KEYSTORE_PASSWORD`, `ME_KEY_ALIAS`, `ME_KEY_PASSWORD` (the
release key is `~/keystores/me-release.jks`, its password beside it). `ME_CERT_SHA256` in
`release.yml` is that key's certificate SHA-256.

Shorebird needs no stored key: the workflows sign in with GitHub's OIDC token
(`permissions: id-token: write`, `SHOREBIRD_PROJECT_ID`) as the organization's "GitHub Actions"
service account. Its trust rules allow `release.yml` on tags `v*` and `patch.yml` on `main`
(`shorebird service-accounts trust list "GitHub Actions"`).

The workflows build with Flutter 3.50.2. Only APKs from Shorebird releases accept patches, so
install one from GitHub Releases rather than a local build.

## Licences

Literata and Inter (SIL OFL 1.1) and Fluent UI System Icons (MIT): see `third_party/`.
