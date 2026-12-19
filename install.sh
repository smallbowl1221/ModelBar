#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")" && pwd -P)"
source_app="$root/dist/ModelBar.app"
destination="$HOME/Applications/ModelBar.app"

if [[ $# != 0 ]]; then
    printf 'Usage: %s\n' "$0"
    exit 2
fi
if [[ ! -d "$source_app" ]]; then
    printf '%s\n' 'Run ./build.sh first.' >&2
    exit 1
fi
/usr/bin/codesign --verify --strict "$source_app"
if [[ "$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$source_app/Contents/Info.plist")" != com.modelbar.app ]]; then
    printf '%s\n' 'Unexpected build bundle identifier.' >&2
    exit 1
fi
if [[ -L "$destination" || ( -e "$destination" && ! -d "$destination" ) ]]; then
    printf 'Unexpected installation destination: %s\n' "$destination" >&2
    exit 1
fi
if [[ -d "$destination" ]]; then
    if [[ "$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$destination/Contents/Info.plist")" != com.modelbar.app ]]; then
        printf 'Existing application has a different bundle identifier: %s\n' "$destination" >&2
        exit 1
    fi
    "$source_app/Contents/MacOS/ModelBar" --require-closed "$destination"
fi

mkdir -p "$HOME/Applications"
stage="$(mktemp -d "$HOME/Applications/.modelbar-install.XXXXXX")"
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
/usr/bin/ditto "$source_app" "$stage/ModelBar.app"
/usr/bin/codesign --verify --strict "$stage/ModelBar.app"
if [[ -d "$destination" ]]; then
    mv "$destination" "$stage/Previous.app"
fi
mv "$stage/ModelBar.app" "$destination"
printf 'Installed %s\n' "$destination"
