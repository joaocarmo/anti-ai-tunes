#!/bin/sh
# Prints the release notes for a version: its CHANGELOG.md section, then the install note.
# Fails when CHANGELOG.md has no section for the version, for example when a tag is on the wrong commit.
# Usage: scripts/release-notes.sh 0.1.1
set -eu
cd "$(dirname "$0")/.."

version=$1
awk -v heading="## [$version]" '
    index($0, heading) == 1 { found = 1; next }
    found && /^## \[/ { exit }
    found && /^\[/ { exit }
    found { print }
    END {
        if (!found) {
            print "release-notes.sh: CHANGELOG.md has no \"" heading "\" section" > "/dev/stderr"
            exit 1
        }
    }
' CHANGELOG.md
cat .github/release-install-note.md
