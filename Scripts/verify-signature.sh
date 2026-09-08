#!/bin/zsh
set -euo pipefail
project_dir="${0:A:h:h}"
source "$project_dir/Scripts/signing-policy.zsh"
candidate="${1:-$project_dir/dist/MeetingAssist.app}"

actual_identifier=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$candidate/Contents/Info.plist")
if [[ "$actual_identifier" != "$meeting_bundle_identifier" ]]; then
    print -u2 "Ошибка: идентификатор MeetingAssist изменился."
    exit 1
fi
/usr/bin/codesign --verify --deep --strict -R="$meeting_signing_requirement" "$candidate"
actual_requirement=$(/usr/bin/codesign -d -r- "$candidate" 2>/dev/null)
if [[ "$actual_requirement" != "designated => $meeting_signing_requirement" ]]; then
    print -u2 "Ошибка: правило идентичности MeetingAssist изменилось."
    exit 1
fi
print "Подпись MeetingAssist проверена: $meeting_signing_sha1"
