#!/bin/zsh
set -euo pipefail

project_root="$(cd "$(dirname "$0")/.." && pwd)"
app_bundle="$project_root/.build/MonoRoute.app"

if [[ ! -d "$app_bundle" ]]; then
    print -u2 "MonoRoute has not been built. Run Scripts/build.sh first."
    exit 1
fi

open "$app_bundle"
