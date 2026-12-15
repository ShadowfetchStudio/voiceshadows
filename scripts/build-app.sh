#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
config="${1:-release}"
case "$config" in
    debug|release) ;;
    *) echo "Usage: $0 [debug|release]" >&2; exit 2 ;;
esac

swift build -c "$config"
bin_dir="$(swift build -c "$config" --show-bin-path)"
mkdir -p dist
stage="$(mktemp -d "$PWD/dist/.build-app.XXXXXXXX")"
app="$stage/VoiceShadows.app"
previous="$stage/previous.app"
cleanup() {
    if [[ -d "$previous" && ! -e dist/VoiceShadows.app ]]; then
        mv "$previous" dist/VoiceShadows.app || return 1
    fi
    rm -rf "$stage"
}
trap cleanup EXIT

mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 755 "$bin_dir/VoiceShadows" "$app/Contents/MacOS/VoiceShadows"
cp Resources/Info.plist "$app/Contents/"
cp Resources/AppIcon.icns "$app/Contents/Resources/"
# Only the generated local bundle stores the checkout location.
plutil -insert VoiceShadowsProjectRoot -string "$(pwd -P)" "$app/Contents/Info.plist"
plutil -lint "$app/Contents/Info.plist" Resources/VoiceShadows.entitlements

identity="${CODESIGN_IDENTITY:-}"
if [[ -z "$identity" ]]; then
    identity="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development/ && !found {print $2; found=1}' || true)"
fi
if [[ -z "$identity" ]]; then
    identity="-"
    echo "No Apple Development signing identity available. Using an ad-hoc signature." >&2
fi

codesign --force --options runtime --sign "$identity" --entitlements Resources/VoiceShadows.entitlements "$app"
codesign --verify --deep --strict --verbose=2 "$app"

if [[ -e dist/VoiceShadows.app ]]; then mv dist/VoiceShadows.app "$previous"; fi
mv "$app" dist/VoiceShadows.app
echo "Built $PWD/dist/VoiceShadows.app"
