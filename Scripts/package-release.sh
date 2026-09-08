#!/bin/zsh
set -euo pipefail
project_dir="${0:A:h:h}"
cd "$project_dir"
meeting_python="${MEETING_DMG_PYTHON:-$project_dir/.build/dmg-venv/bin/python3}"
if [[ ! -x "$meeting_python" ]] || ! "$meeting_python" -c 'import dmgbuild, ds_store, mac_alias' 2>/dev/null; then
    print -u2 "Сначала установите Scripts/requirements-release.txt по инструкции docs/DEVELOPMENT.md."
    exit 1
fi
zsh Scripts/build.sh
zsh Scripts/package-dmg.sh
