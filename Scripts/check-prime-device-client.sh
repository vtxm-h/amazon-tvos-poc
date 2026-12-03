#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
xcrun swiftc -swift-version 5 -warnings-as-errors -module-cache-path .build/ModuleCache \
    App/Playback/AmazonResourceResponse.swift \
    App/Library/{LibraryCatalog,LibraryRepository,LibrarySynopsis}.swift \
    App/AmazonService/PrimeDevice{Protocol,Authentication,CredentialStore,Client,Library,Details,Playback}.swift \
    Tests/PrimeDevice{Checks,AuthenticationChecks,LibraryChecks,ClientChecks,DetailsChecks,PlaybackChecks}.swift \
    Tests/LibrarySynopsisChecks.swift \
    -o .build/prime-device-checks
.build/prime-device-checks
