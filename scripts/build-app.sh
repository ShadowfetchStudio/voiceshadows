#!/usr/bin/env bash
# Builds VoiceShadows.app.
#
#   scripts/build-app.sh [debug|release] [--portable] [--output DIR]
#
# By default the bundle records this checkout so it keeps using the checkout's VoiceData/
# and .runtime/ (the layout every earlier build used). --portable leaves that out, so the
# app uses ~/Library/Application Support/VoiceShadows and its bundled engine scripts.
# --output puts the app somewhere other than dist/. SWIFT_SCRATCH_PATH moves build products.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
config=release
portable=0
output="$PWD/dist"
while (( $# > 0 )); do
    case "$1" in
        debug|release) config="$1" ;;
        --portable) portable=1 ;;
        --output) [[ $# -ge 2 ]] || { echo "--output needs a folder" >&2; exit 2; }; output="$2"; shift ;;
        *) echo "Usage: $0 [debug|release] [--portable] [--output DIR]" >&2; exit 2 ;;
    esac
    shift
done

scratch=()
if [[ -n "${SWIFT_SCRATCH_PATH:-}" ]]; then scratch=(--scratch-path "$SWIFT_SCRATCH_PATH"); fi
swift build -c "$config" ${scratch[@]+"${scratch[@]}"}
bin_dir="$(swift build -c "$config" ${scratch[@]+"${scratch[@]}"} --show-bin-path)"
mkdir -p "$output"
output="$(cd "$output" && pwd -P)"
stage="$(mktemp -d "$output/.build-app.XXXXXXXX")"
app="$stage/VoiceShadows.app"
previous="$stage/previous.app"
cleanup() {
    if [[ -d "$previous" && ! -e "$output/VoiceShadows.app" ]]; then
        mv "$previous" "$output/VoiceShadows.app" || return 1
    fi
    rm -rf "$stage"
}
trap cleanup EXIT

mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/runtime"
install -m 755 "$bin_dir/VoiceShadows" "$app/Contents/MacOS/VoiceShadows"
cp Resources/Info.plist "$app/Contents/"
cp Resources/AppIcon.icns "$app/Contents/Resources/"
# The engine and its setup travel with the app, so a copy without a checkout can set up
# and run the engine from Application Support.
install -m 644 runtime/engine.py runtime/requirements.txt "$app/Contents/Resources/runtime/"
install -m 755 runtime/setup.sh "$app/Contents/Resources/runtime/"
if (( ! portable )); then
    plutil -insert VoiceShadowsProjectRoot -string "$(pwd -P)" "$app/Contents/Info.plist"
fi
plutil -lint "$app/Contents/Info.plist" Resources/VoiceShadows.entitlements

identity="${CODESIGN_IDENTITY:-$(scripts/signing-identity.sh)}"
if [[ "$identity" == "-" ]]; then
    echo "No Apple Development signing identity available. Using an ad-hoc signature." >&2
fi

sign_args=(--force --options runtime --sign "$identity" --entitlements Resources/VoiceShadows.entitlements)
if [[ "$identity" != "-" ]]; then
    sign_args+=(--timestamp)
fi
codesign "${sign_args[@]}" "$app"
codesign --verify --deep --strict --verbose=2 "$app"

if [[ -e "$output/VoiceShadows.app" ]]; then mv "$output/VoiceShadows.app" "$previous"; fi
mv "$app" "$output/VoiceShadows.app"
echo "Built $output/VoiceShadows.app"
