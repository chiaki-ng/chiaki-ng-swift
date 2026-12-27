#!/bin/zsh
# Compiles AppIcon.icon into an app and adds its Info.plist entries. Run it before the app is signed.
set -eu

if (( $# < 3 )); then
    echo 'usage: compile-app-icon.sh macosx|iphoneos|iphonesimulator <resources dir> <Info.plist> [tag]' >&2
    exit 1
fi
platform="$1"
resources="$2"
info_plist="$3"
version_tag="${4:-}"
packaging_dir="$(cd "$(dirname "$0")" && pwd)"
case "$platform" in
    macosx) devices=(--target-device mac) ;;
    iphoneos|iphonesimulator) devices=(--target-device iphone --target-device ipad) ;;
    *) echo "Unknown platform: $platform" >&2; exit 1 ;;
esac

work_dir="$(mktemp -d)"
trap 'rm -rf "$work_dir"' EXIT
icon="$packaging_dir/AppIcon.icon"
if [[ -n "$version_tag" ]]; then
    swift "$packaging_dir/tag-app-icon.swift" "$icon" "$work_dir/AppIcon.icon" "$version_tag"
    icon="$work_dir/AppIcon.icon"
fi
if ! xcrun actool "$icon" --compile "$resources" --platform "$platform" --minimum-deployment-target 26.0 \
    "${devices[@]}" --app-icon AppIcon --output-partial-info-plist "$work_dir/icon.plist" \
    --output-format human-readable-text > "$work_dir/actool.log" 2>&1; then
    cat "$work_dir/actool.log" >&2
    exit 1
fi

# actool can leave the icon out and still succeed, and the DMG uses the Mac app's .icns as its volume icon.
expected=(Assets.car)
if [[ "$platform" == macosx ]]; then
    expected+=(AppIcon.icns)
fi
for file in "${expected[@]}"; do
    if [[ ! -s "$resources/$file" ]]; then
        cat "$work_dir/actool.log" >&2
        echo "actool did not produce $file from $icon" >&2
        exit 1
    fi
done
/usr/libexec/PlistBuddy -c "Merge $work_dir/icon.plist" "$info_plist"
