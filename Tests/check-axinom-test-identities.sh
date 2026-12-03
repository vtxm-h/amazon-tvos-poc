#!/bin/sh
set -eu
preflight="$(dirname "$0")/../Scripts/check-axinom-test-identities.sh"
scratch=$(mktemp -d)
trap 'rm -f "$scratch/app.plist"; rmdir "$scratch"' EXIT
check() {
    platform=$1
    app=$2
    tests=$3
    expected=$4
    plutil -create xml1 "$scratch/app.plist"
    plutil -insert CFBundleIdentifier -string "$app" "$scratch/app.plist"
    if PLATFORM_NAME="$platform" PRODUCT_BUNDLE_IDENTIFIER="$tests" SCRIPT_INPUT_FILE_0="$scratch/app.plist" \
        sh "$preflight" >/dev/null 2>&1; then actual=pass; else actual=fail; fi
    [ "$actual" = "$expected" ] || { echo "Unexpected preflight result for $platform / $app / $tests" >&2; exit 1; }
}
app=org.playbacklab.AxinomLibraryTest
tests=org.playbacklab.AxinomLibraryUITests
check appletvos "$app" "$tests" pass
check appletvos org.playbacklab.FairPlayPOC "$tests" fail
check appletvos "$app" org.playbacklab.FairPlayPOCUITests fail
check appletvos org.playbacklab.FairPlayPOC org.playbacklab.FairPlayPOCUITests fail
check appletvsimulator org.playbacklab.FairPlayPOC org.playbacklab.FairPlayPOCUITests pass
echo "PASS 5 Axinom UI test identity preflights"
