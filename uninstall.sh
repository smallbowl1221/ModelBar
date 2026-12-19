#!/bin/bash
set -euo pipefail
destination="$HOME/Applications/ModelBar.app"

if [[ $# != 0 && ( $# != 1 || "$1" != --settings ) ]]; then
    printf 'Usage: %s [--settings]\n' "$0"
    exit 2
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
    binary="$destination/Contents/MacOS/ModelBar"
    /usr/bin/codesign --verify --strict "$destination"
    "$binary" --require-closed "$destination"
    "$binary" --unregister-login
    rm -rf -- "$destination"
    printf 'Removed %s\n' "$destination"
fi

if [[ "${1:-}" == --settings ]] && /usr/bin/defaults read com.modelbar.app >/dev/null 2>&1; then
    if read -r -p 'Delete the ModelBar preferences? [y/N] ' answer && [[ "$answer" == y || "$answer" == Y ]]; then
        /usr/bin/defaults delete com.modelbar.app
        printf '%s\n' 'Removed ModelBar preferences.'
    fi
fi
