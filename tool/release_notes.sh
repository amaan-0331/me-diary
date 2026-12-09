#!/usr/bin/env bash
# Prints the GitHub release notes for a Me version: docs/releases/<version>.md, then the
# notes of its Shorebird patches (docs/releases/<version>-patches.md), then how to install.
# release.yml and patch.yml publish this. Me reads it to show what an update brings
# (package:self_updater), so keep the `## Patch <n>` and `## Install` headings.
#
#   tool/release_notes.sh 0.1.0                  # print the notes
#   tool/release_notes.sh 0.1.0 --check-patch 3  # fail unless patch 3 has notes
#
# To republish by hand (say the patch went out but publishing its notes failed):
#   tool/release_notes.sh 0.1.0 > notes.md && gh release edit v0.1.0 --notes-file notes.md
set -euo pipefail

cd "$(dirname "$0")/.."
version=${1:?usage: tool/release_notes.sh <version> [--check-patch <n>]}
notes=docs/releases/$version.md
patches=docs/releases/$version-patches.md

if [ ! -f "$notes" ]; then
  echo "Write the release notes first: $notes" >&2
  exit 1
fi

if [ -f "$patches" ]; then
  # Only `## Patch <n>` headings, so Me can tell the patches apart.
  bad=$(grep -nE '^##[^#]' "$patches" | grep -vE '^[0-9]+:## Patch [0-9]+[[:space:]]*$' || true)
  if [ -n "$bad" ]; then
    echo "$patches: use only '## Patch <n>' headings (### and below are fine):" >&2
    echo "$bad" >&2
    exit 1
  fi
fi

if [ "${2:-}" = --check-patch ]; then
  n=${3:?--check-patch needs a patch number}
  lines=0
  if [ -f "$patches" ]; then
    # Non-empty, non-heading lines under `## Patch <n>`, up to the next `## ` heading.
    lines=$(awk -v n="$n" '
      /^##[^#]/ { inside = ($0 ~ "^## Patch " n "[[:space:]]*$"); next }
      inside && NF && !/^#/ { count++ }
      END { print count + 0 }
    ' "$patches")
  fi
  if [ "$lines" -eq 0 ]; then
    echo "Write the notes for patch $n first: a '## Patch $n' section in $patches (newest at the top)." >&2
    exit 1
  fi
  exit 0
fi

cat "$notes"
if [ -f "$patches" ]; then
  printf '\n'
  cat "$patches"
fi
printf '\n## Install\n\nMe offers this update when it starts. For a first install, download `me-%s.apk` below and open it. It installs over earlier versions and keeps your diary.\n' "$version"
