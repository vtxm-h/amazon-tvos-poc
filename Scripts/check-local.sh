#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
plutil -lint FairPlayPOC.xcodeproj/project.pbxproj
xmllint --noout FairPlayPOC.xcodeproj/xcshareddata/xcschemes/FairPlayPOC.xcscheme
xcrun swiftc -parse App/FairPlayPOCApp.swift
xcrun swiftc -swift-version 5 -warnings-as-errors -module-cache-path .build/ModuleCache \
    App/Playback/*.swift App/Library/{LibraryCatalog,LibraryRepository}.swift App/Library/Prime/PrimeCatalog.swift \
    App/AmazonService/{LoginWithAmazon,AmazonCredentialStore,AmazonServiceClient}.swift \
    Tests/{EngineProbe,AmazonContextChecks,TitlePlaybackSessionChecks,AmazonServiceClientChecks}.swift -o .build/engine-probe
.build/engine-probe "${1:-unit}"

if [[ ${1:-unit} == unit ]]; then
    xcrun swiftc -swift-version 5 -warnings-as-errors -module-cache-path .build/ModuleCache \
        App/Library/{LibraryCatalog,LibraryRepository}.swift Tests/LibraryCatalogChecks.swift -o .build/library-checks
    .build/library-checks
    xcrun swiftc -swift-version 5 -warnings-as-errors -module-cache-path .build/ModuleCache \
        App/Library/{LibraryCatalog,LibraryRepository}.swift App/Library/Prime/*.swift \
        Tests/PrimeLibraryChecks.swift -o .build/prime-library-checks
    .build/prime-library-checks
    bash Scripts/check-prime-device-client.sh
    xcrun swiftc -swift-version 5 -warnings-as-errors -module-cache-path .build/ModuleCache \
        App/Library/LibraryPosterCache.swift Tests/LibraryPosterCacheChecks.swift -o .build/library-poster-cache-checks
    .build/library-poster-cache-checks
fi

