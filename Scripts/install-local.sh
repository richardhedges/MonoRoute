#!/bin/zsh
set -euo pipefail

project_root="$(cd "$(dirname "$0")/.." && pwd)"
driver="$project_root/.build/MonoRoute.app/Contents/Resources/MonoRouteMic.driver"

if [[ ! -d "$driver" ]]; then
    print -u2 "MonoRoute has not been built. Run Scripts/build.sh first."
    exit 1
fi

sudo "$project_root/Installer/install-driver.sh" "$driver"
