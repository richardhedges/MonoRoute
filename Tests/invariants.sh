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

if rg -n "GoXLR" \
    --glob '!**/OutputDeviceIconCatalog.swift' \
    "$project_root/App" \
    "$project_root/Bridge" \
    "$project_root/Driver" \
    "$project_root/Installer" \
    "$project_root/Scripts"; then
    print -u2 "Invariant failed: product code contains interface-specific names."
    exit 1
fi

if rg -n "Discord" \
    --glob '!**/AudioProcessMonitor.swift' \
    "$project_root/App" \
    "$project_root/Bridge" \
    "$project_root/Driver" \
    "$project_root/Installer" \
    "$project_root/Scripts"; then
    print -u2 "Invariant failed: Discord handling escaped its presentation adapter."
    exit 1
fi

icon_test_dir="$(mktemp -d /tmp/monoroute-icon-tests.XXXXXX)"
trap 'rm -rf "$icon_test_dir"' EXIT
swiftc \
    -module-cache-path "$icon_test_dir/module-cache" \
    "$project_root/App/Sources/OutputDeviceIconCatalog.swift" \
    "$project_root/Tests/OutputDeviceIconCatalogTests.swift" \
    -o "$icon_test_dir/output-device-icon-tests"
"$icon_test_dir/output-device-icon-tests"

print "MonoRoute invariants passed."
