#!/bin/zsh
set -euo pipefail
project_dir="${0:A:h:h}"
cd "$project_dir"
source "$project_dir/Scripts/signing-policy.zsh"

# Fail before touching the current release if its permanent identity is unavailable.
meeting_requested_identity="${MEETING_SIGN_IDENTITY:-}"
if [[ -n "$meeting_requested_identity" && "${meeting_requested_identity:u}" != "$meeting_signing_sha1" ]]; then
    print -u2 "Смена подписи MeetingAssist через MEETING_SIGN_IDENTITY запрещена. Уберите эту переменную."
    exit 1
fi
if ! /usr/bin/security find-identity -v -p codesigning | /usr/bin/awk -v identity="$meeting_signing_sha1" \
    '$2 == identity { found = 1 } END { exit !found }'; then
    print -u2 "Нет доступа к постоянному сертификату PuntDevCert ($meeting_signing_sha1)."
    print -u2 "Сборка остановлена. Текущее приложение сохранено; замена сертификата не выполняется."
    exit 1
fi
if [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' Resources/Info.plist)" != "$meeting_bundle_identifier" ]]; then
    print -u2 "Сборка остановлена: идентификатор MeetingAssist должен оставаться $meeting_bundle_identifier."
    exit 1
fi
export CLANG_MODULE_CACHE_PATH="$project_dir/.build/ModuleCache"
export SWIFTPM_MODULECACHE_OVERRIDE="$project_dir/.build/ModuleCache"
swift build -c release --disable-sandbox --cache-path "$project_dir/.build/cache" --config-path "$project_dir/.build/config" --security-path "$project_dir/.build/security"
binary_dir=$(swift build -c release --show-bin-path --disable-sandbox --cache-path "$project_dir/.build/cache" --config-path "$project_dir/.build/config" --security-path "$project_dir/.build/security")
meeting_stage_dir=$(mktemp -d "$project_dir/.build/release-stage.XXXXXX")
trap 'rm -rf -- "$meeting_stage_dir"' EXIT
bundle="$meeting_stage_dir/MeetingAssist.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
install -m 755 "$binary_dir/MeetingAssist" "$bundle/Contents/MacOS/MeetingAssist"
install -m 644 Resources/Info.plist "$bundle/Contents/Info.plist"
swift Scripts/make-icon.swift "$project_dir/.build/AppIcon.iconset"
iconutil -c icns "$project_dir/.build/AppIcon.iconset" -o "$bundle/Contents/Resources/AppIcon.icns"
install -m 644 Vendor/FluidAudio/LICENSE "$bundle/Contents/Resources/FluidAudio-LICENSE.txt"
install -m 644 THIRD_PARTY_NOTICES.md "$bundle/Contents/Resources/THIRD_PARTY_NOTICES.md"
/usr/bin/ditto Vendor/FluidAudio/ThirdPartyLicenses "$bundle/Contents/Resources/ThirdPartyLicenses"
/usr/bin/codesign --force --sign "$meeting_signing_sha1" --identifier "$meeting_bundle_identifier" --timestamp=none "$bundle"
zsh Scripts/verify-signature.sh "$bundle"
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$bundle" "$meeting_stage_dir/MeetingAssist-macOS-arm64.zip"
/usr/bin/unzip -tq "$meeting_stage_dir/MeetingAssist-macOS-arm64.zip"
mkdir -p "$project_dir/dist"
swift Scripts/publish-app.swift "$bundle" "$project_dir/dist/MeetingAssist.app"
mv -f "$meeting_stage_dir/MeetingAssist-macOS-arm64.zip" "$project_dir/dist/MeetingAssist-macOS-arm64.zip"
# A process may still be using the previous bundle. Keep its files until it exits;
# deleting or overwriting them can invalidate macOS checks of that running process.
if [[ -d "$bundle" ]]; then
    mkdir -p "$project_dir/.build/replaced-apps"
    mv "$meeting_stage_dir" "$project_dir/.build/replaced-apps/${meeting_stage_dir:t}"
fi
print "Приложение и архив собраны с постоянной подписью: $project_dir/dist/MeetingAssist.app"
