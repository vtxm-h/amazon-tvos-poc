#!/bin/sh
# Runs while building the UI test target, before Xcode can install either product.
set -eu
case "${PLATFORM_NAME:?}" in
    appletvsimulator) exit 0 ;;
    appletvos) ;;
    *) echo "Unexpected platform for tvOS UI tests" >&2; exit 1 ;;
esac
app_id=$(plutil -extract CFBundleIdentifier raw -o - "${SCRIPT_INPUT_FILE_0:?}")
if [ "$app_id" != org.playbacklab.AxinomLibraryTest ] ||
   [ "${PRODUCT_BUNDLE_IDENTIFIER:?}" != org.playbacklab.AxinomLibraryUITests ]; then
    echo "Physical UI tests require the dedicated Axinom app and UI test bundle. Check both PLAYBACK_DEBUG IDs." >&2
    exit 1
fi
