#!/bin/zsh
set -euo pipefail

project_root="$(cd "$(dirname "$0")/.." && pwd)"

property_write_files=(
    ${(f)"$(rg -l "AudioObjectSetPropertyData" "$project_root/App/Sources" || true)"}
)
if (( ${#property_write_files} != 1 )) ||
    [[ "${property_write_files[1]:-}" != \
        "$project_root/App/Sources/ProcessRoute.swift" ]] ||
    [[ "$(rg -c "AudioObjectSetPropertyData" \
        "$project_root/App/Sources/ProcessRoute.swift")" != "1" ]] ||
    ! rg -q "kAudioDevicePropertyIOProcStreamUsage" \
        "$project_root/App/Sources/ProcessRoute.swift"; then
    print -u2 \
        "Invariant failed: only the IOProc stream-usage write is permitted."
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
