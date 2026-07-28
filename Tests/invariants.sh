#!/bin/zsh
set -euo pipefail

project_root="$(cd "$(dirname "$0")/.." && pwd)"

if rg -n "AudioObjectSetPropertyData" "$project_root/App/Sources"; then
    print -u2 "Invariant failed: the app must not write audio properties."
    exit 1
fi

if rg -n \
    "AudioObjectSetPropertyData.*Default|Default.*AudioObjectSetPropertyData" \
    "$project_root/App/Sources"; then
    print -u2 "Invariant failed: the app must not write default audio devices."
    exit 1
fi

if rg -n "GoXLR|Discord" \
    "$project_root/App" \
    "$project_root/Bridge" \
    "$project_root/Driver" \
    "$project_root/Installer" \
    "$project_root/Scripts"; then
    print -u2 "Invariant failed: product code contains interface/application-specific names."
    exit 1
fi

print "MonoRoute invariants passed."
