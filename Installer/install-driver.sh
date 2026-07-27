#!/bin/zsh
set -euo pipefail

if [[ "$#" -ne 1 ]]; then
    print -u2 "Usage: install-driver.sh /path/to/MonoRouteMic.driver"
    exit 2
fi

source_bundle="$1"
install_root="/Library/Audio/Plug-Ins/HAL"
installed_bundle="$install_root/MonoRouteMic.driver"

if [[ ! -d "$source_bundle" ]]; then
    print -u2 "Driver bundle not found: $source_bundle"
    exit 1
fi

mkdir -p "$install_root"
if [[ -e "$installed_bundle" ]]; then
    backup_root="/private/tmp/MonoRoute-driver-backup"
    mkdir -p "$backup_root"
    backup_bundle="$backup_root/MonoRouteMic.driver.$(date +%Y%m%d-%H%M%S)"
    ditto "$installed_bundle" "$backup_bundle"
fi
ditto "$source_bundle" "$installed_bundle"
chown -R root:wheel "$installed_bundle"
chmod -R go-w "$installed_bundle"
/usr/bin/killall -9 coreaudiod
