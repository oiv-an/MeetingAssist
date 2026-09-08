#!/bin/zsh
set -euo pipefail
project_dir="${0:A:h:h}"
cd "$project_dir"
source Scripts/signing-policy.zsh

meeting_python="${MEETING_DMG_PYTHON:-$project_dir/.build/dmg-venv/bin/python3}"
if [[ ! -x "$meeting_python" ]] || ! "$meeting_python" -c 'import dmgbuild, ds_store, mac_alias' 2>/dev/null; then
    print -u2 "Нужны инструменты упаковки из Scripts/requirements-release.txt. Настройка описана в docs/DEVELOPMENT.md."
    exit 1
fi
meeting_bundle="$project_dir/dist/MeetingAssist.app"
meeting_zip="$project_dir/dist/MeetingAssist-macOS-arm64.zip"
zsh Scripts/verify-signature.sh "$meeting_bundle"
meeting_version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$meeting_bundle/Contents/Info.plist")
if [[ "$meeting_version" != "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)" ]]; then
    print -u2 "Версия пакета отличается от исходников. Сначала выполните Scripts/build.sh."
    exit 1
fi
if [[ "$(lipo -archs "$meeting_bundle/Contents/MacOS/MeetingAssist")" != "arm64" ]]; then
    print -u2 "В этом установщике ожидается сборка для Apple Silicon."
    exit 1
fi
if [[ ! -f "$meeting_zip" ]]; then
    print -u2 "Нет ZIP текущей сборки. Сначала выполните Scripts/build.sh."
    exit 1
fi

mkdir -p .build
meeting_stage=$(mktemp -d "$project_dir/.build/dmg-stage.XXXXXX")
meeting_mounted=false
cleanup() {
    local result=$?
    if [[ "$meeting_mounted" == true ]]; then
        if ! hdiutil detach "$meeting_stage/mounted" -quiet; then
            print -u2 "Образ остался подключён: $meeting_stage/mounted. Извлеките его вручную."
            return 1
        fi
    fi
    rm -rf -- "$meeting_stage"
    return "$result"
}
trap cleanup EXIT

# Retain the original ZIP and verify that both packages carry the same signed application.
ditto -x -k "$meeting_zip" "$meeting_stage/unzipped"
zsh Scripts/verify-signature.sh "$meeting_stage/unzipped/MeetingAssist.app"
diff -qr "$meeting_bundle" "$meeting_stage/unzipped/MeetingAssist.app"

export CLANG_MODULE_CACHE_PATH="$project_dir/.build/ModuleCache"
swift Scripts/make-dmg-background.swift "$meeting_stage/background"
"$meeting_python" -m dmgbuild -s Scripts/dmg-settings.py \
    -D "app=$meeting_bundle" -D "background=$meeting_stage/background/installer.png" \
    "MeetingAssist" "$meeting_stage/MeetingAssist-macOS-arm64.dmg"
hdiutil verify "$meeting_stage/MeetingAssist-macOS-arm64.dmg"
meeting_format=$(hdiutil imageinfo -plist "$meeting_stage/MeetingAssist-macOS-arm64.dmg" | plutil -extract Format raw -o - -)
[[ "$meeting_format" == "UDZO" ]]
mkdir "$meeting_stage/mounted"
hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$meeting_stage/mounted" \
    "$meeting_stage/MeetingAssist-macOS-arm64.dmg" > /dev/null
meeting_mounted=true
"$meeting_python" Scripts/verify-dmg-layout.py "$meeting_stage/mounted"
zsh Scripts/verify-signature.sh "$meeting_stage/mounted/MeetingAssist.app"
diff -qr "$meeting_bundle" "$meeting_stage/mounted/MeetingAssist.app"
hdiutil detach "$meeting_stage/mounted" -quiet
meeting_mounted=false

mv -f "$meeting_stage/MeetingAssist-macOS-arm64.dmg" dist/MeetingAssist-macOS-arm64.dmg
(
    cd dist
    shasum -a 256 MeetingAssist-macOS-arm64.dmg MeetingAssist-macOS-arm64.zip > "$meeting_stage/SHA256SUMS.txt"
)
mv -f "$meeting_stage/SHA256SUMS.txt" dist/SHA256SUMS.txt
print "Готов установщик MeetingAssist $meeting_version: $project_dir/dist/MeetingAssist-macOS-arm64.dmg"
