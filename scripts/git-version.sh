#!/bin/bash
set -eu
cd "${SRCROOT:-$(dirname "$0")/..}"
tag="${RELEASE_TAG:-}"
if [[ -z "$tag" && -e .git ]]; then
    tag=$(git describe --tags --abbrev=0 --match 'v[0-9]*.[0-9]*.[0-9]*' --match '[0-9]*.[0-9]*.[0-9]*' HEAD 2>/dev/null || true)
fi
if [[ "$tag" =~ ^v?[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    printf '%s\n' "${tag#v}"
elif [[ -n "${RELEASE_TAG:-}" ]]; then
    echo "Expected a release tag like v1.2.3" >&2
    exit 1
else
    /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Info.plist
fi
