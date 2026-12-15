#!/usr/bin/env bash
# Builds a signed Release VoiceShadows.app and installs it at ${INSTALL_DIR:-/Applications}.
#
#   scripts/install.sh [--force] [--portable]
#
# The new copy is staged beside the destination and swapped in with renames, so the path
# (and the Dock icon pointing at it) stays the same. The previous copy is kept as
# VoiceShadows.app.previous until the swap succeeds. A running copy is never replaced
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
previous="$target.previous"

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
    if [[ -n "$staging" ]]; then rm -rf "$staging"; fi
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

rm -rf "$previous"
if [[ -e "$target" ]]; then mv "$target" "$previous"; fi
if ! mv "$staging/$name" "$target"; then
    echo "Could not move the new copy into place. Restoring the previous copy." >&2
    if [[ -e "$previous" ]]; then mv "$previous" "$target"; fi
    exit 1
fi
codesign --verify --deep --strict "$target"
rm -rf "$previous"
echo "Installed $target ($(defaults read "$target/Contents/Info" CFBundleShortVersionString))"
