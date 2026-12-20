#!/bin/bash
# Writes a release tag's version into CFBundleShortVersionString, so the
# built app reports it.
#
# Usage: scripts/set_version.sh <tag> [<Info.plist>]
#
# The repository keeps the version at a placeholder, and release.yml runs
# this before building. The tag must be vX.Y.Z.
set -euo pipefail

if [ "$#" -lt 1 ] || [ "$#" -gt 2 ]; then
    echo "usage: $0 <tag> [<Info.plist>]" >&2
    exit 2
fi
readonly TAG="$1"
readonly PLIST="${2:-$(dirname "$0")/../Resources/Info.plist}"

if ! [[ "$TAG" =~ ^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]]; then
    echo "error: invalid release tag '$TAG'" >&2
    exit 1
fi

# Edit the string in place so the rest of the file keeps its formatting.
perl -0pi -e \
    's{(<key>CFBundleShortVersionString</key>\s*<string>)[^<]*(</string>)}{${1}'"${TAG#v}"'${2}}' \
    "$PLIST"
"$(dirname "$0")/check_tag_version.sh" "$TAG" "$PLIST"
echo "Set CFBundleShortVersionString to ${TAG#v}"
