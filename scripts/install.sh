#!/usr/bin/env bash
# Builds a signed Release VoiceShadows.app and installs it at ${INSTALL_DIR:-/Applications}.
#
#   scripts/install.sh [--force] [--portable]
#
# The new copy is staged beside the destination and swapped in with renames, so the path
# (and the Dock icon pointing at it) stays the same. The previous copy is kept in
# the unique staging folder until the installed signature verifies. A running copy is never replaced
# unless you pass --force. User data (VoiceData, the engine runtime, preferences) is never
# touched. By default the app keeps using this checkout's VoiceData/ and .runtime/, like
# build-app.sh. --portable installs an app that uses ~/Library/Application Support instead.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
force=0
build_args=(release)
for argument in "$@"; do
    case "$argument" in
        --force) force=1 ;;
        --portable) build_args+=(--portable) ;;
        *) echo "Usage: $0 [--force] [--portable]" >&2; exit 2 ;;
    esac
done

install_dir="${INSTALL_DIR:-/Applications}"
name="VoiceShadows.app"
mkdir -p "$install_dir"
install_dir="$(cd "$install_dir" && pwd -P)"
target="$install_dir/$name"
if [[ -L "$target" || ( -e "$target" && ! -d "$target" ) ]]; then
    echo "Expected an application directory at $target. Nothing was changed." >&2
    exit 1
fi
if [[ -d "$target" ]]; then
    current_id="$(plutil -extract CFBundleIdentifier raw "$target/Contents/Info.plist")"
    if [[ "$current_id" != com.shadowfetch.voiceshadows ]]; then
        echo "The existing folder is not VoiceShadows. Nothing was changed." >&2
        exit 1
    fi
fi

if pgrep -f "^$target/Contents/MacOS/VoiceShadows" >/dev/null 2>&1; then
    if (( ! force )); then
        echo "VoiceShadows is running from $target. Quit it first, or run again with --force to replace it anyway." >&2
        exit 1
    fi
    echo "VoiceShadows is running from $target. Replacing it because of --force; the running copy keeps working until you quit it." >&2
fi

work="$(mktemp -d "${TMPDIR:-/tmp}/voiceshadows-install.XXXXXXXX")"
staging=""
cleanup() {
    rm -rf "$work"
    if [[ -n "$staging" ]]; then
        if [[ -d "$staging/previous.app" ]]; then
            # A failed rename or interrupted install must never destroy the previous copy.
            if [[ ! -e "$target" ]] && mv "$staging/previous.app" "$target"; then
                echo "Restored the previous copy." >&2
            else
                echo "Previous copy retained at $staging/previous.app" >&2
                return 1
            fi
        fi
        rm -rf "$staging"
    fi
}
trap cleanup EXIT

scripts/build-app.sh "${build_args[@]}" --output "$work"
built="$work/$name"
codesign --verify --deep --strict "$built"
signature="$(codesign -dvv "$built" 2>&1 | sed -n 's/^Authority=//p' | head -1)"
echo "Signed by: ${signature:-ad hoc signature}"

# Stage on the destination volume so the swap is a rename, not a copy.
staging="$(mktemp -d "$install_dir/.$name.staging.XXXXXXXX")"
ditto "$built" "$staging/$name"

codesign --verify --deep --strict "$staging/$name"
previous="$staging/previous.app"
if [[ -d "$target" ]]; then mv "$target" "$previous"; fi
mv "$staging/$name" "$target"
if ! codesign --verify --deep --strict "$target"; then
    echo "Installed signature verification failed." >&2
    mv "$target" "$staging/failed.app"
    exit 1
fi
rm -rf "$previous"
echo "Installed $target ($(plutil -extract CFBundleShortVersionString raw "$target/Contents/Info.plist"))"
