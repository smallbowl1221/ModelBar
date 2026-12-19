#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")" && pwd -P)"
cd "$root"

if [[ "$(uname -s)" != Darwin || "$(uname -m)" != arm64 ]]; then
    printf '%s\n' 'Build ModelBar on Apple Silicon macOS.'
    exit 1
fi
export CLANG_MODULE_CACHE_PATH="$root/dist/.cache/clang"
mkdir -p "$CLANG_MODULE_CACHE_PATH"
options=(
    --scratch-path "$root/dist/.build"
    --cache-path "$root/dist/.cache/swiftpm"
    --config-path "$root/dist/.swiftpm/configuration"
    --security-path "$root/dist/.swiftpm/security"
    --manifest-cache none
)
if [[ "${MODELBAR_SWIFTPM_NO_SANDBOX:-0}" == 1 ]]; then
    options+=(--disable-sandbox)
fi
if [[ "${1:-}" == --test ]]; then
    swift test "${options[@]}"
    exit
fi
if [[ $# != 0 ]]; then
    printf 'Usage: %s [--test]\n' "$0"
    exit 2
fi

release=(-c release --arch arm64 -debug-info-format none)
swift build "${options[@]}" "${release[@]}"
binary_dir="$(swift build "${options[@]}" "${release[@]}" --show-bin-path)"
stage="$(mktemp -d "$root/dist/.package.XXXXXX")"
destination="$root/dist/ModelBar.app"
staged_app="$stage/ModelBar.app"
finish() {
    if [[ -d "$stage/Previous.app" && ! -e "$destination" ]]; then
        if ! mv "$stage/Previous.app" "$destination"; then
            printf 'Previous bundle is available at %s\n' "$stage/Previous.app" >&2
            return
        fi
    fi
    rm -rf -- "$stage"
}
trap finish EXIT
mkdir -p "$staged_app/Contents/MacOS" "$staged_app/Contents/Resources"
install -m 755 "$binary_dir/ModelBar" "$staged_app/Contents/MacOS/ModelBar"
install -m 644 "$root/Resources/Info.plist" "$staged_app/Contents/Info.plist"
install -m 644 "$root/Resources/AppIcon.icns" "$staged_app/Contents/Resources/AppIcon.icns"
/usr/bin/plutil -lint "$staged_app/Contents/Info.plist"
/usr/bin/codesign --force --sign - --timestamp=none "$staged_app"
/usr/bin/codesign --verify --strict "$staged_app"
if [[ -L "$destination" || ( -e "$destination" && ! -d "$destination" ) ]]; then
    printf 'Unexpected build destination: %s\n' "$destination" >&2
    exit 1
fi
if [[ -d "$destination" ]]; then
    mv "$destination" "$stage/Previous.app"
fi
mv "$staged_app" "$destination"
printf '%s\n' "$destination"
